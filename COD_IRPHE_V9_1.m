% =========================================================================
% COD_IRPHE_V9_0.m
% Algoritmo de visão computacional para análise de sloshing
%
% Referência teórica:
%   Bäuerlein & Avila (2021), J. Fluid Mech. 925, A22
%   "Phase lag predicts nonlinear response maxima in liquid-sloshing experiments"
%
% Grandeza central medida — X̂ (%) conforme Sec. 3.2 e Eq. 7.1 do artigo:
%
%   X(t) = [Σ ξi · (h_est_px + ζi)] / [Σ (h_est_px + ζi)]
%
%   onde ξi são coordenadas relativas ao centro do tanque (px),
%   ζi = delta_h = y_ref_local - perfil(x) é a elevação da superfície (px),
%   e h_est_px = h_agua_mm / px_to_mm é a altura estática em pixels.
%
%   Como Σ(ξi · h_est) = h_est · Σ(ξi) = 0 por simetria,
%   a fórmula simplifica para X(t) ≈ Σ(ξi·ζi) / (w_roi · h_est_px),
%   que é equivalente à Eq. 7.1 do artigo: X = [∫ ξ·ζ dξ] / (w·h).
%
%   X̂(%) = amplitude_pico_a_pico_de_X(t)_em_mm / w_tanque_mm * 100
%
% Correções em relação à V8:
%   [V9-A] Flag MOSTRAR_FRAMES adicionada: permite desligar a janela de
%          visualização frame a frame para acelerar o processamento.
%   [V9-B] y_ref_local calculado AUTOMATICAMENTE como a mediana do perfil
%          detectado em frames sem agitação (primeiros frames do vídeo,
%          antes de t_inicio). Isso elimina a dependência do valor fixo
%          nivel_agua_original=1471 que estava ~100-150px acima do real,
%          inflando delta_h e causando superestimação de ~30-40% no X̂.
%          O usuário pode sobrescrever fornecendo y_ref_override.
%   [V9-C] px_to_mm recalculado a partir da distância entre os dois dots
%          de rastreamento (distância física conhecida = dist_dots_mm).
%          Isso substitui o valor hardcoded 0.437 que subestimava a escala.
%   [V9-D] Denominador do CM fixado em w_roi_px * h_est_px (constante) em
%          vez de Σ(coluna), alinhando com a Eq. 7.1 do artigo e
%          eliminando dependência de variações de segundo ordem nas ondas.
%
% Correções herdadas da V8 (mantidas):
%   [BUG 1] Offset DC do CM removido antes de calcular amplitude.
%   [BUG 2] ref_dots calculado dinamicamente (média da janela estacionária).
%   [BUG 3] primeiro_shift_detectado exige detecção simultânea dos 2 dots.
%   [BUG 4] findpeaks com MinPeakProminence para suprimir picos espúrios.
%
% Autor original: Gabriel (gabri)
% Revisão: V9.1 — Março 2025
%
% Correções V9.1:
%   [V9.1-A] y_ref_local: detecção dinâmica por vídeo substituída por
%            calibração ÚNICA nos 3 primeiros frames do 1º vídeo.
%            A câmera não se move entre os vídeos → y_ref é o mesmo
%            para todos. A detecção por vídeo falhava perto da ressonância
%            porque o transiente começa cedo e Canny detecta reflexos.
%   [V9.1-B] Fase: xcorr substituída por regressão senoidal direta
%            (A·cos(ωt) + B·sin(ωt)). Elimina dois bugs do método anterior:
%            (1) convenção de sinal oposta entre x_tank e x_cm que fazia
%            xcorr achar lag errado; (2) conversão lag→graus com mod()
%            que criava saltos de ±360° espúrios.
%            Novo resultado esperado: ~0° para Ω<<1, ~-90° na ressonância.
% =========================================================================

clear all; close all;

% =========================================================================
% BLOCO 0 — PARÂMETROS QUE O USUÁRIO DEVE VERIFICAR/AJUSTAR
% =========================================================================

% --- [V9-A] Controle da visualização frame a frame ---
% true  → mostra a janela com perfil, dots e CM a cada frame (lento, para debug)
% false → sem janela gráfica, processa ~5-10x mais rápido
MOSTRAR_FRAMES = false;

% --- Dimensões físicas do tanque ---
w_tanque_mm  = 500;   % largura do tanque (mm)
h_agua_mm    = 400;   % altura da água em repouso (mm) — h/w = 0.8 conforme artigo

% --- [V9-C] Distância física entre os dois dots de rastreamento ---
% Meça no setup físico a distância real entre os centros dos dois dots.
% O código calculará px_to_mm = dist_dots_mm / dist_dots_px automaticamente.
% Se não souber, deixe NaN e o código usará o valor legado 0.437.
dist_dots_mm = NaN;   % <-- PREENCHA com a distância real em mm (ex: 460.0)

% --- [V9-B] Sobrescrita manual da linha d'água (opcional) ---
% Se quiser forçar um y_ref_local específico (em px dentro da ROI), coloque aqui.
% Se NaN, o código detecta automaticamente a partir de frames de repouso.
y_ref_override = NaN;   % ex: 482 para usar o valor do código anterior

% =========================================================================
% BLOCO 1 — CONFIGURAÇÕES GLOBAIS DE ROI E CAMINHOS
% =========================================================================

% --- ROI principal (janela da superfície livre) ---
y_min = 990;  y_max = 2000;
x_min = 435;  x_max = 1515;

w_roi = x_max - x_min + 1;   % Largura da ROI: 1081 px
h_roi = y_max - y_min + 1;   % Altura da ROI:  1011 px

% --- ROI secundária (faixa com os pontos de rastreamento) ---
y_dot_min = 1848;
y_dot_max = 1951;
x_dot_min = x_min;
x_dot_max = x_max;

% --- Paths ---
freq = {'0900','0905','0910','0915','0920','0925','0930','0935', ...
        '0940','0945','0950','0955','0960','0970','0980','0990','1000','1010'};

output_folder     = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\imagens\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\dados_brutos\';

% =========================================================================
% BLOCO 2 — JANELAS TEMPORAIS (regime estacionário)
%         0900  0905 0910 0915 0920 0925 0930 0935 0940 0945 0950 0955 0960 0970 0980 0990 1000 1010
% =========================================================================
t_inicio = [30,   30,  30,  20,  20,  20,  20,  20,  20,  20,  30,  20,  20,  10,  10,  10,  10,  10];
t_final  = [140, 140, 110,  90,  90,  95,  95,  95,  80,  80, 140, 100,  80,  60,  60,  65,  70,  65];

% =========================================================================
% BLOCO 3 — FREQUÊNCIA NATURAL E PRÉ-ALOCAÇÃO DOS VETORES DE RESULTADO
% =========================================================================

% Frequência natural teórica do modo 1 (Eq. da relação de dispersão):
%   ω₁² = g · (π/w) · tanh(π·h/w)
% Para w = 500mm = 0.5m, h = 400mm = 0.4m:
g      = 9.81;
w_m    = w_tanque_mm / 1000;   % 0.5 m
h_m    = h_agua_mm   / 1000;   % 0.4 m
omega1 = sqrt(g * (pi/w_m) * tanh(pi * h_m / w_m));   % rad/s
f1_hz  = omega1 / (2*pi);                              % Hz
fprintf('Frequência natural f₁ = %.4f Hz  (ω₁ = %.4f rad/s)\n', f1_hz, omega1);

media_maior_amp_mm_array      = zeros(length(freq), 1);
media_menor_amp_mm_array      = zeros(length(freq), 1);
media_altura_mm_array         = zeros(length(freq), 1);
media_deslocamento_cm_array   = zeros(length(freq), 1);
fase_graus_array              = zeros(length(freq), 1);
amplitude_total_cm_pct_array  = zeros(length(freq), 1);
% Amplitudes da superfície livre em % da largura (para reproduzir Fig. 5a)
media_crista_pct_array        = zeros(length(freq), 1);   % ζ_crista / w * 100  (positivo)
media_vale_pct_array          = zeros(length(freq), 1);   % |ζ_vale|  / w * 100 (positivo)
media_altura_pct_array        = zeros(length(freq), 1);   % (ζ_crista + |ζ_vale|) / w * 100
px_to_mm_array                = zeros(length(freq), 1);   % calibração por vídeo
y_ref_array                   = zeros(length(freq), 1);   % linha d'água por vídeo

% =========================================================================
% BLOCO 4 — LOOP PRINCIPAL
% =========================================================================
for j = 1:length(freq)

    nom_video = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\064_" + freq(j) + ".mp4"];
    video     = VideoReader(nom_video);
    nFrames   = floor(video.Duration * video.FrameRate);

    frame_inicial = max(1,       round(t_inicio(j) * video.FrameRate));
    frame_final   = min(nFrames, round(t_final(j)  * video.FrameRate));

    fprintf('Vídeo %s: frames %d–%d  (%.1fs–%.1fs)\n', ...
        freq{j}, frame_inicial, frame_final, t_inicio(j), t_final(j));

    % =====================================================================
    % BLOCO 4.1 — CALIBRAÇÃO px_to_mm A PARTIR DOS DOTS (V9-C)
    %
    % Lê um frame estático (o primeiro frame do vídeo, antes de qualquer
    % agitação) e detecta os dots para medir a distância em pixels.
    % Se dist_dots_mm for NaN, usa o valor legado 0.437.
    % =====================================================================
    frame_cal = read(video, 1);
    gray_cal  = frame_cal(:, :, 1);

    roi_dots_cal = gray_cal(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
    [~, w_d_cal] = size(roi_dots_cal);
    half_w_cal   = floor(w_d_cal / 2);

    % Detecta dot esquerdo
    roi_L_cal = roi_dots_cal(:, 1:half_w_cal);
    min_L_cal = double(min(roi_L_cal(:)));
    bin_L_cal = imclearborder(bwareaopen(roi_L_cal < (min_L_cal + 60), 10));
    props_L_cal = regionprops(bin_L_cal, 'Centroid','Area','Eccentricity');
    idx_L_cal   = find([props_L_cal.Area] > 20 & [props_L_cal.Area] < 600 & [props_L_cal.Eccentricity] < 0.9);

    % Detecta dot direito
    roi_R_cal = roi_dots_cal(:, half_w_cal+1:end);
    min_R_cal = double(min(roi_R_cal(:)));
    bin_R_cal = imclearborder(bwareaopen(roi_R_cal < (min_R_cal + 60), 10));
    props_R_cal = regionprops(bin_R_cal, 'Centroid','Area','Eccentricity');
    idx_R_cal   = find([props_R_cal.Area] > 20 & [props_R_cal.Area] < 600 & [props_R_cal.Eccentricity] < 0.9);

    px_to_mm_video = 0.437062937;   % valor legado (fallback)

    if ~isnan(dist_dots_mm) && ~isempty(idx_L_cal) && ~isempty(idx_R_cal)
        [~, iL] = max([props_L_cal(idx_L_cal).Area]);
        [~, iR] = max([props_R_cal(idx_R_cal).Area]);
        cx_L_cal = props_L_cal(idx_L_cal(iL)).Centroid(1);
        cx_R_cal = props_R_cal(idx_R_cal(iR)).Centroid(1) + half_w_cal;

        dist_dots_px = abs(cx_R_cal - cx_L_cal);
        px_to_mm_video = dist_dots_mm / dist_dots_px;
        fprintf('  Calibração: dots a %.1fpx → px_to_mm = %.6f mm/px\n', ...
            dist_dots_px, px_to_mm_video);
    else
        if ~isnan(dist_dots_mm)
            warning('Vídeo %s: dots não detectados no frame 1 — usando px_to_mm legado.', freq{j});
        end
        fprintf('  px_to_mm = %.6f mm/px (legado)\n', px_to_mm_video);
    end
    px_to_mm_array(j) = px_to_mm_video;

    % =====================================================================
    % BLOCO 4.2 — y_ref_local  [V9-1: único para todos os vídeos]
    %
    % A câmera não se moveu entre os vídeos, portanto a linha d'água de
    % repouso é A MESMA em todos os vídeos.
    %
    % Estratégia: calibrar y_ref UMA ÚNICA VEZ usando os PRIMEIROS vídeos
    % da série (baixas frequências, longe da ressonância), onde o transiente
    % inicial é pequeno e a superfície está essencialmente em repouso nos
    % primeiros segundos. Perto da ressonância o transiente começa cedo
    % e a detecção por Canny detecta reflexos, inflando y_ref erroneamente.
    %
    % O valor calibrado é usado inalterado para TODOS os vídeos.
    % Se y_ref_override for fornecido, esse valor prevalece.
    % =====================================================================
    if ~isnan(y_ref_override)
        % Valor manual fornecido pelo usuário — usa diretamente
        y_ref_local = y_ref_override;
        if j == 1
            fprintf('  y_ref_local = %d px  [manual, fixo para todos os vídeos]\n', y_ref_local);
        end

    elseif j == 1
        % ---- Calibração única: lê os 3 primeiros frames estáticos ----
        % (frames 1 a 3, antes de qualquer movimento)
        n_frames_calib = 3;
        perfis_calib   = NaN(n_frames_calib, w_roi);

        for k_calib = 1:n_frames_calib
            fr_c   = read(video, k_calib);
            gr_c   = fr_c(:,:,1);
            roi_c  = gr_c(y_min:y_max, x_min:x_max);
            filt_c = imgaussfilt(roi_c, 2);
            bw_c   = bwareaopen(imdilate(edge(filt_c,'Canny',[0.02 0.1]), strel('line',5,0)), 50);
            p_c    = NaN(1, w_roi);
            for col = 1:w_roi
                idx_col = find(bw_c(:,col), 1, 'first');
                if ~isempty(idx_col), p_c(col) = idx_col; end
            end
            p_c = fillmissing(filloutliers(p_c,'linear','movmedian',30),'pchip');
            perfis_calib(k_calib, :) = p_c;
        end

        perfil_medio_calib = median(perfis_calib, 1, 'omitnan');
        y_ref_local = round(median(perfil_medio_calib, 'omitnan'));

        fprintf('  y_ref_local calibrado no 1º vídeo (%s Hz): %d px\n', freq{j}, y_ref_local);
        fprintf('  Este valor será usado FIXO para todos os %d vídeos.\n', length(freq));
    end
    % Para j>1 sem override: y_ref_local já tem o valor calibrado no j==1
    y_ref_array(j) = y_ref_local;

    % Altura estática da coluna de água em pixels (usada no cálculo do CM)
    % Representa h = 400mm convertido para pixels — é o "peso" estático
    % de cada coluna para o cálculo do momento de área.
    altura_estatica_px = h_agua_mm / px_to_mm_video;

    % [V9-D] Denominador fixo do CM: w_roi * h_est_px
    % Isso é equivalente a w*h em mm² (Eq. 7.1 do artigo), sem depender
    % de variações em Σ(coluna) causadas pela forma instantânea da onda.
    denominador_cm_fixo = w_roi * altura_estatica_px;

    % =====================================================================
    % BLOCO 4.3 — INICIALIZAÇÃO DE VETORES
    % =====================================================================
    surface_profiles    = NaN(nFrames, w_roi);
    amp_left_time       = NaN(nFrames, 1);
    amp_right_time      = NaN(nFrames, 1);
    deslocamento_cm     = NaN(nFrames, 1);
    posicao_tanque_time = NaN(nFrames, 1);
    posicao_global_time = NaN(nFrames, 1);
    maior_amp_por_frame = NaN(nFrames, 1);
    menor_amp_por_frame = NaN(nFrames, 1);

    posicao_anterior_tanque  = 0;
    perfil_anterior          = NaN(1, w_roi);
    last_cx_L                = NaN;
    last_cx_R                = NaN;
    jump_threshold_temporal  = 300;
    primeiro_shift_detectado = false;

    % =====================================================================
    % BLOCO 4.4 — LOOP DE FRAMES
    % =====================================================================
    for k = frame_inicial:frame_final

        frame = read(video, k);
        gray  = frame(:, :, 1);

        % ==================================================================
        % PARTE 1: RASTREAMENTO DO TANQUE
        % ==================================================================
        roi_dots = gray(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
        [~, w_d] = size(roi_dots);
        half_w   = floor(w_d / 2);

        roi_L = roi_dots(:, 1:half_w);
        roi_R = roi_dots(:, half_w+1:end);

        tol_escuro = 60;

        % Dot esquerdo
        min_L  = double(min(roi_L(:)));
        bin_L  = imclearborder(bwareaopen(roi_L < (min_L + tol_escuro), 10));
        props_L     = regionprops(bin_L, 'Centroid','Area','Eccentricity');
        idx_valid_L = find([props_L.Area] > 20 & [props_L.Area] < 600 & [props_L.Eccentricity] < 0.9);

        dot_L_detectado = false;
        if ~isempty(idx_valid_L)
            [~, idx_max] = max([props_L(idx_valid_L).Area]);
            centroid_L   = props_L(idx_valid_L(idx_max)).Centroid;
            last_cx_L    = centroid_L(1);
            dot_L_detectado = true;
        end

        % Dot direito
        min_R  = double(min(roi_R(:)));
        bin_R  = imclearborder(bwareaopen(roi_R < (min_R + tol_escuro), 10));
        props_R     = regionprops(bin_R, 'Centroid','Area','Eccentricity');
        idx_valid_R = find([props_R.Area] > 20 & [props_R.Area] < 600 & [props_R.Eccentricity] < 0.9);

        dot_R_detectado = false;
        if ~isempty(idx_valid_R)
            [~, idx_max] = max([props_R(idx_valid_R).Area]);
            c_temp       = props_R(idx_valid_R(idx_max)).Centroid;
            centroid_R   = [c_temp(1) + half_w, c_temp(2)];
            last_cx_R    = centroid_R(1);
            dot_R_detectado = true;
        end

        % Cálculo do shift do tanque
        % [BUG 3] Só aceita o primeiro shift se AMBOS os dots são detectados
        % neste frame (evita usar centroide obsoleto da memória)
        center_shift = posicao_anterior_tanque;

        if dot_L_detectado && dot_R_detectado
            current_avg_x        = (last_cx_L + last_cx_R) / 2;
            posicao_global_atual = current_avg_x + x_min - 1;
            posicao_global_time(k) = posicao_global_atual;

            if ~primeiro_shift_detectado
                center_shift = posicao_global_atual;
                primeiro_shift_detectado = true;
            else
                raw_shift = posicao_global_atual - posicao_anterior_tanque;
                if abs(raw_shift) < 20
                    alpha        = 0.3;
                    center_shift = alpha * posicao_global_atual + (1-alpha) * posicao_anterior_tanque;
                else
                    center_shift = posicao_anterior_tanque;
                end
            end
        end

        posicao_anterior_tanque = center_shift;
        posicao_tanque_time(k)  = center_shift;

        % Coluna do centro do tanque na ROI local
        mid_col_frame = round(center_shift - x_min + 1);
        mid_col_frame = max(2, min(w_roi-1, mid_col_frame));

        % ==================================================================
        % PARTE 2: DETECÇÃO DO PERFIL DA SUPERFÍCIE LIVRE
        % ==================================================================
        roi_gray     = gray(y_min:y_max, x_min:x_max);
        roi          = roi_gray;
        roi_filtered = imgaussfilt(roi_gray, 2);
        bw_edges     = edge(roi_filtered, 'Canny', [0.02 0.1]);
        bw_dilated   = imdilate(bw_edges, strel('line', 5, 0));
        bw           = bwareaopen(bw_dilated, 50);

        perfil = NaN(1, w_roi);
        for col = 1:w_roi
            idx = find(bw(:, col), 1, 'first');
            if ~isempty(idx), perfil(col) = idx; end
        end

        % ==================================================================
        % PARTE 3: FILTRAGEM DO PERFIL
        % ==================================================================
        perfil = fillmissing(filloutliers(perfil, 'linear', 'movmedian', 30), 'pchip');
        perfil = movmedian(fillmissing(perfil, 'nearest'), 5);

        if k > frame_inicial
            if any(abs(perfil - perfil_anterior) > jump_threshold_temporal)
                perfil = perfil_anterior;
            end
        end
        perfil_anterior = perfil;

        % ==================================================================
        % PARTE 4: CÁLCULO DO CM (V9-D — denominador fixo)
        %
        % delta_h = y_ref_local - perfil
        %   Positivo quando a superfície está ACIMA do repouso (crista).
        %   Negativo quando está ABAIXO (vale).
        %
        % Fórmula do CM (equivalente à Eq. 7.1 do artigo):
        %   X(t) = Σ(ξi · (h_est + ζi)) / (w_roi · h_est)
        %   que simplifica para Σ(ξi · ζi) / (w_roi · h_est)
        %   pois Σ(ξi · h_est) = h_est · Σ(ξi) = 0 por simetria.
        %
        % Usando denominador FIXO (w_roi · h_est) em vez de Σ(coluna):
        %   - Elimina dependência de segunda ordem nas ondas grandes.
        %   - Alinha diretamente com a Eq. 7.1 do artigo.
        % ==================================================================
        delta_h = y_ref_local - perfil;   % ζ em pixels
        surface_profiles(k, :) = delta_h;

        if ~isnan(mid_col_frame)
            % Coordenadas X relativas ao centro do tanque (pixels)
            x_coords_relative = (1:w_roi) - mid_col_frame;

            % Coluna de água total: usada para a soma ponderada
            coluna_agua_px = max(0, altura_estatica_px + delta_h);
            valid          = ~isnan(coluna_agua_px);

            if any(valid)
                % Numerador: momento de área
                momento = sum(x_coords_relative(valid) .* coluna_agua_px(valid));

                % [V9-D] Denominador FIXO — não varia com a forma da onda
                % Equivalente a w * h em unidades de pixels²
                x_cm_relativo_px = momento / denominador_cm_fixo;

                % Deslocamento do CM em mm (ainda com possível offset DC,
                % removido em pós-processamento no Bloco 4.5)
                deslocamento_cm(k) = x_cm_relativo_px * px_to_mm_video;
            else
                deslocamento_cm(k) = NaN;
            end
        end

        % Amplitudes esquerda/direita relativas ao centro do tanque
        if mid_col_frame > 1 && mid_col_frame < w_roi
            left_signal  = delta_h(1:mid_col_frame);
            right_signal = delta_h(mid_col_frame+1:end);
            if any(~isnan(left_signal))
                [~, idx] = max(abs(left_signal));
                amp_left_time(k)  = left_signal(idx) * px_to_mm_video;
            end
            if any(~isnan(right_signal))
                [~, idx] = max(abs(right_signal));
                amp_right_time(k) = right_signal(idx) * px_to_mm_video;
            end
        end

        if ~all(isnan(delta_h))
            maior_amp_por_frame(k) = max(delta_h, [], 'omitnan');
            menor_amp_por_frame(k) = min(delta_h, [], 'omitnan');
        end

        % ==================================================================
        % PARTE 5: VISUALIZAÇÃO FRAME A FRAME (V9-A — controlável)
        % ==================================================================
        if MOSTRAR_FRAMES
            imshow(roi); hold on;
            plot(1:w_roi, perfil, 'r', 'LineWidth', 2);

            yline(y_ref_local,  'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2);
            xline(mid_col_frame,'Color', [0, 1, 0],    'LineStyle', '--', 'LineWidth', 1.5);
            xline(w_roi/2,      'Color', [0.5,0.5,0.5],'LineStyle', ':');

            offset_y = y_dot_min - y_min;
            if exist('centroid_L','var') && ~isnan(centroid_L(1))
                plot(centroid_L(1), centroid_L(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
            end
            if exist('centroid_R','var') && ~isnan(centroid_R(1))
                plot(centroid_R(1), centroid_R(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
            end

            if ~isnan(deslocamento_cm(k))
                cm_plot = mid_col_frame + (deslocamento_cm(k) / px_to_mm_video);
                plot(cm_plot, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6);
            end

            title(sprintf('Frame %d | y\\_ref=%d | shift=%.1f', k, y_ref_local, center_shift));
            drawnow; hold off;
        end

    end % fim do loop de frames

    % =====================================================================
    % BLOCO 4.5 — PÓS-PROCESSAMENTO: REMOÇÃO DO OFFSET DC
    %
    % [BUG 2] Referência dinâmica do centro do tanque
    % [BUG 1] Remoção do offset DC do CM antes do cálculo de amplitude
    % =====================================================================

    % [BUG 2] Referência do tanque = posição média dos dots na janela estacionária
    pos_global_valida = posicao_global_time(frame_inicial:frame_final);
    pos_global_valida = pos_global_valida(~isnan(pos_global_valida));

    if ~isempty(pos_global_valida)
        ref_dots_x_calculada = mean(pos_global_valida);
    else
        ref_dots_x_calculada = 972;
        warning('Vídeo %s: sem detecção de dots — usando ref=972.', freq{j});
    end

    % Posição do tanque em mm, centrada em zero
    posicao_tanque_corrigida = posicao_tanque_time - ref_dots_x_calculada;
    posicao_tanque_mm_zero   = posicao_tanque_corrigida * px_to_mm_video;
    posicao_tanque_mm_zero   = posicao_tanque_mm_zero - mean(posicao_tanque_mm_zero(~isnan(posicao_tanque_mm_zero)));

    % [BUG 1] Remove offset DC do CM na janela estacionária
    cm_janela   = deslocamento_cm(frame_inicial:frame_final);
    offset_dc   = mean(cm_janela, 'omitnan');
    deslocamento_cm_corrigido = deslocamento_cm - offset_dc;

    fprintf('  Offset DC CM removido: %.4f mm | ref_dots_x: %.2f px\n', ...
        offset_dc, ref_dots_x_calculada);

    % =====================================================================
    % BLOCO 4.6 — CÁLCULO DA FASE (CORRELAÇÃO CRUZADA)  [V9-1: corrigido]
    %
    % Convenção de sinal:
    %   posicao_tanque_mm_zero > 0 quando o tanque vai para a DIREITA.
    %   deslocamento_cm_corrigido: quando o tanque vai para a direita,
    %     mid_col_frame aumenta → x_coords_relative diminui → x_cm diminui.
    %   Os dois sinais têm convenção OPOSTA por construção.
    %   Para que xcorr funcione corretamente (lag≈0 para Ω<<1) precisamos
    %   trabalhar com sinais na mesma convenção: invertemos o CM.
    %
    % Método:
    %   Ajuste senoidal diretamente ao sinal do CM (mais robusto que xcorr
    %   para sinais curtos ou com ruído). Fase = atan2 dos coeficientes
    %   da regressão: x_cm(t) = A·cos(ωt) + B·sin(ωt).
    %   φ = atan2(-B, A) em relação ao tanque (que oscila como cos(ωt)).
    %
    %   Convenção final (igual ao artigo Fig.12b/13b):
    %     φ = 0°   → CM em fase com o tanque   (Ω << 1)
    %     φ = -90° → CM atrasado 90° do tanque  (ressonância)
    %     φ = -180° → CM em oposição            (Ω >> 1)
    % =====================================================================
    freq_hz_atual  = str2double(freq{j}) / 1000;
    omega_atual    = 2 * pi * freq_hz_atual;        % rad/s da excitação

    valid_idx = frame_inicial:frame_final;
    valid_idx = valid_idx(~isnan(deslocamento_cm_corrigido(valid_idx)) & ...
                          ~isnan(posicao_tanque_mm_zero(valid_idx)));

    if length(valid_idx) > round(2 * video.FrameRate)
        t_local  = (valid_idx - valid_idx(1))' / video.FrameRate;   % s, começa em 0
        y_cm_fit = deslocamento_cm_corrigido(valid_idx);

        % Remove tendência linear residual
        y_cm_fit = detrend(y_cm_fit);

        % Regressão: y_cm = A*cos(ωt) + B*sin(ωt)
        % O tanque (excitação) é proporcional a cos(ωt).
        % φ = atan2(-B, A) dá o atraso do CM em relação ao coseno.
        C_mat = [cos(omega_atual * t_local), sin(omega_atual * t_local)];
        coefs = C_mat \ y_cm_fit;
        A_fit = coefs(1);
        B_fit = coefs(2);

        fase_rad = atan2(-B_fit, A_fit);    % atraso: negativo = CM atrasado
        fase_graus_array(j) = rad2deg(fase_rad);

        % Verificação de sinal: para Ω<<1 o CM acompanha o tanque,
        % mas com convenção oposta (ver comentário acima), então:
        % quando o tanque vai para a direita o CM vai para a esquerda.
        % O artigo define φ como atraso do CM em relação ao TANQUE,
        % com CM em fase com o tanque = φ=0°.
        % Para corrigir a convenção oposta dos sinais, somamos 180°
        % e dobramos para manter no intervalo (-180°, 0°]:
        fase_graus_array(j) = fase_graus_array(j) + 180;
        % Recoloca no intervalo (-180°, 180°]
        if fase_graus_array(j) > 180,  fase_graus_array(j) = fase_graus_array(j) - 360; end
        if fase_graus_array(j) <= -180, fase_graus_array(j) = fase_graus_array(j) + 360; end
    else
        fase_graus_array(j) = NaN;
    end

    fprintf('  Fase: %.1f graus\n', fase_graus_array(j));

    % =====================================================================
    % BLOCO 4.7 — AMPLITUDE DO CM: X̂ = x̂/w  (SEMI-AMPLITUDE, como artigo)
    %
    % O artigo define (Eq. 4.6): x(t) = x̂·cos(ωt + φ)
    % onde x̂ é a SEMI-AMPLITUDE da oscilação.
    % X̂ = x̂/w  (adimensional), X̂(%) = X̂ × 100.
    % Fig. 5b/13a têm eixo Y em X̂(%) = SEMI-AMPLITUDE/w × 100.
    %
    % O código calcula:
    %   x̂_semi⁺ = média dos picos positivos de x(t) ← semi-amplitude lado +
    %   x̂_semi⁻ = média dos vales (como positivo)   ← semi-amplitude lado −
    %
    % Para sinal simétrico: x̂_semi⁺ ≈ x̂_semi⁻ ≈ x̂ do artigo.
    % Para sinal assimétrico (perto da ressonância): média das duas semi-amplitudes.
    %
    % X̂(%) = ((x̂_semi⁺ + x̂_semi⁻) / 2) / w × 100  ← SEMI-AMPLITUDE, como artigo
    %
    % Nota: a versão anterior usava (x̂_semi⁺ + x̂_semi⁻) / w × 100, que é
    % equivalente a pico-a-pico/w, resultando em valores 2× maiores que o artigo.
    % =====================================================================
    cm_janela_corrigida = deslocamento_cm_corrigido(frame_inicial:frame_final);
    cm_limpo = cm_janela_corrigida(~isnan(cm_janela_corrigida));

    if length(cm_limpo) > 10
        amp_estimada     = (max(cm_limpo) - min(cm_limpo)) / 2;
        min_proeminencia = max(0.05, 0.10 * amp_estimada);

        [pks, ~] = findpeaks( cm_limpo, 'MinPeakProminence', min_proeminencia);
        if isempty(pks), pks = max(cm_limpo); end

        [vls, ~] = findpeaks(-cm_limpo, 'MinPeakProminence', min_proeminencia);
        if isempty(vls), vls = -min(cm_limpo); end

        x_hat_semi_pos = mean(pks);   % semi-amplitude lado positivo (mm)
        x_hat_semi_neg = mean(vls);   % semi-amplitude lado negativo (mm, positivo)

        % Semi-amplitude média = x̂ do artigo (Eq. 4.6)
        x_hat_mm = (x_hat_semi_pos + x_hat_semi_neg) / 2;

        % X̂(%) = x̂ / w × 100  — comparável diretamente com Fig. 5b/13a
        amplitude_total_cm_pct_array(j) = (x_hat_mm / w_tanque_mm) * 100;
    else
        x_hat_mm = NaN;
        amplitude_total_cm_pct_array(j) = NaN;
    end

    fprintf('  X̂ semi = %.2f mm → X̂ = %.2f%%  (artigo Fig.5b: ~6.8%% no pico)\n', ...
        x_hat_mm, amplitude_total_cm_pct_array(j));

    % =====================================================================
    % BLOCO 4.8 — MÉDIAS POR VÍDEO
    % =====================================================================
    maior_amp_mm = maior_amp_por_frame * px_to_mm_video;
    menor_amp_mm = menor_amp_por_frame * px_to_mm_video;

    % Média das cristas e vales no regime estacionário
    crista_janela = maior_amp_mm(frame_inicial:frame_final);
    vale_janela   = menor_amp_mm(frame_inicial:frame_final);

    media_maior_amp_mm_array(j) = mean(crista_janela(~isnan(crista_janela)));
    media_menor_amp_mm_array(j) = mean(vale_janela(~isnan(vale_janela)));
    media_altura_mm_array(j)    = media_maior_amp_mm_array(j) - media_menor_amp_mm_array(j);
    cm_abs = abs(deslocamento_cm_corrigido(~isnan(deslocamento_cm_corrigido)));
    media_deslocamento_cm_array(j) = mean(cm_abs);

    % Normaliza pela largura do tanque → ζ/w (%) conforme Fig. 5(a) do artigo
    %   Cristas: positivas (superfície acima do repouso)
    %   Vales:   negativas (superfície abaixo do repouso) → salvo como positivo para plot
    media_crista_pct_array(j)  =  (media_maior_amp_mm_array(j) / w_tanque_mm) * 100;
    media_vale_pct_array(j)    = -(media_menor_amp_mm_array(j) / w_tanque_mm) * 100;
    media_altura_pct_array(j)  =   media_crista_pct_array(j) + media_vale_pct_array(j);

    fprintf('  ζ_crista/w = %.2f%%  |  ζ_vale/w = %.2f%%  |  ΔX CM médio = %.2f mm\n', ...
        media_crista_pct_array(j), media_vale_pct_array(j), media_deslocamento_cm_array(j));

    % =====================================================================
    % BLOCO 4.9 — PLOTS E SALVAMENTO DO VÍDEO ATUAL
    % =====================================================================
    tempo = (1:nFrames) / video.FrameRate;

    % Correção de DC nas séries de amplitude esq/dir
    amp_left_time_corrigido  = amp_left_time  - mean(amp_left_time(~isnan(amp_left_time)));
    amp_right_time_corrigido = amp_right_time - mean(amp_right_time(~isnan(amp_right_time)));

    % F2: Amplitude esquerda/direita
    f2 = figure('Visible', 'off');
    subplot(2,1,1);
    plot(tempo, amp_left_time_corrigido, 'b');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Esquerda'); grid on;
    subplot(2,1,2);
    plot(tempo, amp_right_time_corrigido, 'r');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Direita'); grid on;
    saveas(f2, fullfile(output_folder, ["amp_064_freq_" + freq(j) + "_picos.png"]));

    % F3: Crista e vale do perfil em ζ/w (%) — Fig. 5(a) do artigo (série temporal)
    maior_amp_pct_time = (maior_amp_mm / w_tanque_mm) * 100;   % cristas (positivo)
    menor_amp_pct_time = (menor_amp_mm / w_tanque_mm) * 100;   % vales   (negativo)
    f3 = figure('Visible', 'off');
    plot(tempo, maior_amp_pct_time, 'r', 'LineWidth', 1.2); hold on;
    plot(tempo, menor_amp_pct_time, 'b', 'LineWidth', 1.2);
    yline(0, 'k--', 'LineWidth', 0.8);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('\zeta/w (%)');
    title(['\zeta/w — Cristas e Vales | Freq: ' freq{j}]);
    legend('Cristas', 'Vales'); grid on;
    saveas(f3, fullfile(output_folder, ["amp_064_freq_" + freq(j) + "_maior_menor.png"]));

    % F5: Oscilação do CM (DC-corrigido)
    f5 = figure('Visible', 'off');
    plot(tempo, deslocamento_cm_corrigido, 'b', 'LineWidth', 1);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento CM (mm)');
    title(['Oscilação do CM (DC removido) | Freq: ' freq{j}]); grid on;
    saveas(f5, fullfile(output_folder, ["movimento_cm_064_" + freq(j) + ".png"]));

    % F_tanque: Movimento do tanque
    p_tanque = figure('Visible', 'off');
    plot(tempo, posicao_tanque_mm_zero, 'k', 'LineWidth', 1.5);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento (mm)');
    title('Movimento do Tanque (Excitação)'); grid on;
    saveas(p_tanque, fullfile(output_folder, ["movimento_tanque_064_" + freq(j) + ".png"]));

    % F8: Ciclo de histerese (fase)
    f8 = figure('Visible', 'off');
    plot(posicao_tanque_mm_zero, deslocamento_cm_corrigido, 'b', 'LineWidth', 1.5);
    xlabel('Posição do Tanque (mm)');
    ylabel('Posição do CM (mm)');
    title(['Ciclo de Histerese — Freq: ' freq{j}]);
    grid on; axis equal;
    saveas(f8, fullfile(output_folder, ["fase_ciclo_064_" + freq(j) + ".png"]));

    % Salva séries temporais
    data_com_tanque = [tempo', deslocamento_cm_corrigido];
    save(fullfile(output_folder_dat, "dados_movimento_cm_" + freq(j) + ".dat"), ...
        'data_com_tanque', '-ascii');
    save(fullfile(output_folder_dat, "dados_amplitudes_" + freq(j) + ".dat"), ...
        'media_maior_amp_mm_array', '-ascii');

    close all;
    clear maior_amp_mm menor_amp_mm amp_left_time amp_right_time surface_profiles ...
          deslocamento_cm_corrigido posicao_tanque_mm_zero cm_janela cm_limpo ...
          perfis_repouso

end % fim do loop de frequências

% =========================================================================
% BLOCO 5 — PLOTS FINAIS COMPARATIVOS
% =========================================================================

freq_num = [0.900, 0.905, 0.910, 0.915, 0.920, 0.925, 0.930, 0.935, ...
            0.940, 0.945, 0.950, 0.955, 0.960, 0.970, 0.980, 0.990, 1.000, 1.010];

% Frequência adimensional Ω = f / f₁  (eixo X dos gráficos do artigo)
Omega = freq_num / f1_hz;

% -------------------------------------------------------------------------
% F4: Reprodução da Fig. 5(a) do artigo
%     Eixo Y: ζ/w (%)  — cristas e vales ambos positivos (magnitudes)
%     Eixo X: Ω = f/f₁ (adimensional)
%     Cristas: marcador ▲ verde / Vales: marcador ▼ rosa (como no artigo)
% -------------------------------------------------------------------------
f4 = figure('Visible', 'on');
hold on;
plot(Omega, media_crista_pct_array, 'g-^', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'g', 'MarkerSize', 6, 'DisplayName', 'Cristas');
plot(Omega, media_vale_pct_array,   'm-v', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'm', 'MarkerSize', 6, 'DisplayName', 'Vales');
xlabel('Frequência adimensional  Ω = f / f_1');
ylabel('Amplitude  ζ/w  (%)');
title(['Curva de Resposta da Superfície Livre — Fig. 5(a)  ' ...
       sprintf('[f_1 = %.3f Hz]', f1_hz)]);
legend('Location', 'northwest'); grid on;
xlim([min(Omega)*0.98, max(Omega)*1.02]);
ylim([0, max([media_crista_pct_array; media_vale_pct_array])*1.15 + 1]);
saveas(f4, fullfile(output_folder, "fig5a_amplitude_superficie_omega.png"));

% -------------------------------------------------------------------------
% F4b: Mesmo gráfico com eixo X em Hz (para referência direta)
% -------------------------------------------------------------------------
f4b = figure('Visible', 'on');
hold on;
plot(freq_num, media_crista_pct_array, 'g-^', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'g', 'MarkerSize', 6, 'DisplayName', 'Cristas');
plot(freq_num, media_vale_pct_array,   'm-v', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'm', 'MarkerSize', 6, 'DisplayName', 'Vales');
xlabel('Frequência (Hz)');
ylabel('Amplitude  ζ/w  (%)');
title('Curva de Resposta da Superfície Livre — Fig. 5(a)  [eixo em Hz]');
legend('Location', 'northwest'); grid on;
saveas(f4b, fullfile(output_folder, "fig5a_amplitude_superficie_hz.png"));

% -------------------------------------------------------------------------
% F6: Deslocamento médio absoluto do CM
% -------------------------------------------------------------------------
f6 = figure('Visible', 'on');
plot(Omega, media_deslocamento_cm_array, 'b-o', 'LineWidth', 2, ...
    'MarkerFaceColor', 'b', 'MarkerSize', 5);
xlabel('Frequência adimensional  Ω = f / f_1');
ylabel('Deslocamento médio absoluto do CM (mm)');
title('Deslocamento Médio do Centro de Massa por Frequência'); grid on;
saveas(f6, fullfile(output_folder, "amplitudes_064_media_deslocamento_cm.png"));

% -------------------------------------------------------------------------
% F7: Altura média da onda pico-a-pico em ζ/w (%)
%     = (crista + |vale|) / w * 100
% -------------------------------------------------------------------------
f7 = figure('Visible', 'on');
plot(Omega, media_altura_pct_array, 'k-o', 'LineWidth', 2, ...
    'MarkerFaceColor', 'k', 'MarkerSize', 5);
xlabel('Frequência adimensional  Ω = f / f_1');
ylabel('Altura pico-a-pico  (ζ_{max} + |ζ_{min}|) / w  (%)');
title('Altura Média da Onda por Frequência'); grid on;
saveas(f7, fullfile(output_folder, "amplitudes_064_media_das_alturas.png"));

% -------------------------------------------------------------------------
% F9: Diagrama de fase — Fig. 12b/13b do artigo
%     Eixo X: Ω adimensional
%     Esperado: ~0° para Ω<<1 ; −90° na ressonância ; ~−180° para Ω>>1
% -------------------------------------------------------------------------
f9 = figure('Visible', 'on');
plot(freq_num, fase_graus_array, 'r-o', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'r', 'MarkerSize', 4);
hold on;
yline(  0, 'k--', '0°',    'LabelHorizontalAlignment', 'left');
yline(-90, 'k--', '−90°',  'LabelHorizontalAlignment', 'left');
yline(-180,'k--', '−180°', 'LabelHorizontalAlignment', 'left');
xlabel('Frequência adimensional  Ω = f / f_1');
ylabel('Defasagem (graus)');
title('Diagrama de Fase: Atraso do CM em relação ao Tanque');
grid on; ylim([-200 200]);
saveas(f9, fullfile(output_folder, "diagrama_fase_bode.png"));

% -------------------------------------------------------------------------
% F10: Curva de resposta X̂(%) — Fig. 5(b)/9(a)/13(a) do artigo
%      Eixo Y: X̂ (%) pico-a-pico do CM / w_tanque
%      Eixo X: Ω adimensional
% -------------------------------------------------------------------------
f10 = figure('Visible', 'on');
plot(Omega, amplitude_total_cm_pct_array, 'b-o', 'LineWidth', 2, ...
    'MarkerFaceColor', 'b', 'MarkerSize', 6);
xlabel('Frequência adimensional  Ω = f / f_1');
ylabel('Amplitude  \hat{X}  (%)');
title(['Oscilação do CM (pico a pico) — Fig. 5(b)  ' ...
       sprintf('[f_1 = %.3f Hz]', f1_hz)]);
grid on;
saveas(f10, fullfile(output_folder, "fig5b_amplitude_cm_omega.png"));

% F10b: mesmo gráfico em Hz
f10b = figure('Visible', 'on');
plot(freq_num, amplitude_total_cm_pct_array, 'bo', 'LineWidth', 2, ...
    'MarkerFaceColor', 'b', 'MarkerSize', 6);
xlabel('Frequência (Hz)');
ylabel('Amplitude  \hat{X}  (%)');
title('Oscilação do CM (pico a pico) — Fig. 5(b)  [eixo em Hz]');
xlim([0.88 1.02]); grid on;
saveas(f10b, fullfile(output_folder, "amplitudes_064_cm_total_percent.png"));

% -------------------------------------------------------------------------
% F11: y_ref_local por vídeo (diagnóstico)
% -------------------------------------------------------------------------
f11 = figure('Visible', 'on');
plot(freq_num, y_ref_array, 'ks-', 'LineWidth', 1.5, 'MarkerFaceColor', 'k');
yline(1471 - 990 + 1, 'r--', 'Valor legado (482px)', 'LabelHorizontalAlignment', 'right');
xlabel('Frequência (Hz)'); ylabel('y\_ref\_local (px)');
title('Linha d''água de repouso detectada por vídeo  [diagnóstico]');
grid on;
saveas(f11, fullfile(output_folder, "diagnostico_y_ref.png"));

% -------------------------------------------------------------------------
% F12: px_to_mm por vídeo (diagnóstico)
% -------------------------------------------------------------------------
f12 = figure('Visible', 'on');
plot(freq_num, px_to_mm_array, 'bs-', 'LineWidth', 1.5, 'MarkerFaceColor', 'b');
yline(0.437062937, 'r--', 'Valor legado', 'LabelHorizontalAlignment', 'right');
xlabel('Frequência (Hz)'); ylabel('px\_to\_mm (mm/px)');
title('Calibração de escala por vídeo  [diagnóstico]');
grid on;
saveas(f12, fullfile(output_folder, "diagnostico_px_to_mm.png"));

% =========================================================================
% BLOCO 6 — SALVAMENTO FINAL DOS DADOS
%
% Colunas padrão: [f_Hz, Omega, dado]
% Omega = f / f1  (frequência adimensional, como eixo X do artigo)
% =========================================================================
data_cm_pct            = [freq_num', Omega', amplitude_total_cm_pct_array];
data_media_deslocamento= [freq_num', Omega', media_deslocamento_cm_array];
% Alturas da onda em mm E em % para facilitar comparação
data_media_altura      = [freq_num', Omega', media_altura_mm_array, media_altura_pct_array];
data_media_maior_menor = [freq_num', Omega', media_maior_amp_mm_array, media_menor_amp_mm_array];
% Amplitudes da superfície em ζ/w (%) — Fig. 5(a)
%   col 3: cristas ζ_max/w*100  (positivo)
%   col 4: vales  |ζ_min|/w*100 (positivo)
%   col 5: altura total (crista+vale)/w*100
data_superficie_pct    = [freq_num', Omega', media_crista_pct_array, ...
                          media_vale_pct_array, media_altura_pct_array];
data_fase              = [freq_num', Omega', fase_graus_array];
data_calib             = [freq_num', px_to_mm_array, y_ref_array];

save(fullfile(output_folder_dat, "dados_cm_total_percent.dat"),      'data_cm_pct',            '-ascii');
save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento', '-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"),     'data_media_maior_menor',  '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"),          'data_media_altura',       '-ascii');
save(fullfile(output_folder_dat, "dados_superficie_percent.dat"),    'data_superficie_pct',     '-ascii');
save(fullfile(output_folder_dat, "dados_fase.dat"),                  'data_fase',               '-ascii');
save(fullfile(output_folder_dat, "dados_calibracao.dat"),            'data_calib',              '-ascii');

fprintf('\n=== Processamento completo. Dados em:\n  %s\n', output_folder_dat);
fprintf('    f₁ = %.4f Hz  →  Ω = f/f₁  (coluna 2 dos arquivos .dat)\n', f1_hz);

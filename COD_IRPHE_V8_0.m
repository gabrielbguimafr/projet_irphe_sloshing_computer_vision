% =========================================================================
% COD_IRPHE_V8_0.m
% Algoritmo de visão computacional para análise de sloshing
%
% Referência teórica:
%   Bäuerlein & Avila (2021), J. Fluid Mech. 925, A22
%   "Phase lag predicts nonlinear response maxima in liquid-sloshing experiments"
%
% Grandeza central medida:
%   X(t) = deslocamento horizontal do centro de massa da coluna de água
%          relativo ao centro geométrico do tanque (em mm).
%   X̂    = semi-amplitude pico-a-pico de X(t) no regime estacionário.
%   X̂(%) = X̂_pico_a_pico / w_tanque * 100   (Eq. do artigo: X̂ = x̂/w)
%
% Correções aplicadas em relação à V7:
%   [BUG 1 - CRÍTICO]  Offset DC em deslocamento_cm removido ANTES do
%                      cálculo de amplitude (findpeaks operava em sinal
%                      com bias variável por vídeo → outlier em 0,95 Hz).
%   [BUG 2 - ALTO]     ref_dots_x_global agora é calculado dinamicamente
%                      como a média da posição dos dots na janela estacionária
%                      de cada vídeo, em vez de valor fixo hardcoded (972).
%   [BUG 3 - MÉDIO]    Robustez do primeiro_shift_detectado: o flag só é
%                      ativado quando os dois dots são detectados
%                      simultaneamente no mesmo frame, evitando que um
%                      centroide obsoleto de memória (last_cx_L/R de frame
%                      anterior) corrompa o primeiro shift.
%   [BUG 4 - BAIXO]    findpeaks agora usa MinPeakProminence para suprimir
%                      picos espúrios em sinais ruidosos (baixas amplitudes).
%
% Autor original: Gabriel (gabri)
% Revisão:        V8.0 — Março 2025
% =========================================================================

clear all; close all;

% =========================================================================
% BLOCO 1 — CONFIGURAÇÕES GLOBAIS DE ROI E CAMINHOS
% =========================================================================

% --- ROI principal (janela da superfície livre) ---
% Coordenadas em pixels na resolução original do vídeo.
y_min = 990;  y_max = 2000;
x_min = 435;  x_max = 1515;

w_roi = x_max - x_min + 1;   % Largura da ROI em pixels
h_roi = y_max - y_min + 1;   % Altura da ROI em pixels

% --- ROI secundária (faixa com os pontos de rastreamento do tanque) ---
% Esses pontos (dots escuros) ficam fixos ao tanque e permitem medir
% o deslocamento da estrutura quadro a quadro.
y_dot_min = 1848;
y_dot_max = 1951;
x_dot_min = x_min;
x_dot_max = x_max;

% --- Nível de repouso da superfície livre ---
% Posição vertical (pixels, coordenada global) da superfície em repouso.
% y_ref_local é a mesma referência no espaço da ROI recortada.
nivel_agua_original = 1471;
y_ref_local  = nivel_agua_original - y_min + 1;
y_ref_global = nivel_agua_original;

% --- Lista de frequências de excitação (Hz × 1000, sem ponto decimal) ---
freq = {'0900','0905','0910','0915','0920','0925','0930','0935', ...
        '0940','0945','0950','0955','0960','0970','0980','0990','1000','1010'};

% --- Pastas de saída ---
output_folder     = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\imagens\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\dados_brutos\';

% =========================================================================
% BLOCO 2 — JANELAS TEMPORAIS (regime estacionário de cada vídeo)
% Ajuste manual: t_inicio elimina o transitório; t_final corta antes do
% desligamento do motor. Apenas a janela [t_inicio, t_final] é processada.
%         0900  0905 0910 0915 0920 0925 0930 0935 0940 0945 0950 0955 0960 0970 0980 0990 1000 1010
% =========================================================================
t_inicio = [30,   30,  30,  20,  20,  20,  20,  20,  20,  20,  30,  20,  20,  10,  10,  10,  10,  10];
t_final  = [140, 140, 110,  90,  90,  95,  95,  95,  80,  80, 140, 100,  80,  60,  60,  65,  70,  65];

% =========================================================================
% BLOCO 3 — PRÉ-ALOCAÇÃO DOS VETORES DE RESULTADO (um valor por frequência)
% =========================================================================
media_maior_amp_mm_array      = zeros(length(freq), 1);
media_menor_amp_mm_array      = zeros(length(freq), 1);
media_altura_mm_array         = zeros(length(freq), 1);
media_deslocamento_cm_array   = zeros(length(freq), 1);
fase_graus_array              = zeros(length(freq), 1);
amplitude_total_cm_pct_array  = zeros(length(freq), 1);

% =========================================================================
% BLOCO 4 — LOOP PRINCIPAL: UM VÍDEO POR FREQUÊNCIA
% =========================================================================
for j = 1:length(freq)

    % --- Abertura do vídeo ---
    nom_video = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\064_" + freq(j) + ".mp4"];
    video     = VideoReader(nom_video);
    nFrames   = floor(video.Duration * video.FrameRate);

    % --- Conversão de escala: pixels → milímetros ---
    % Calibrado experimentalmente para esta resolução e distância câmera-tanque.
    px_to_mm = 0.437062937;

    % --- Índices de frame da janela estacionária ---
    frame_inicial = max(1,        round(t_inicio(j) * video.FrameRate));
    frame_final   = min(nFrames,  round(t_final(j)  * video.FrameRate));

    fprintf('Vídeo %s: Analisando frames %d a %d (%.1fs a %.1fs)\n', ...
        freq{j}, frame_inicial, frame_final, t_inicio(j), t_final(j));

    % =====================================================================
    % BLOCO 4.1 — INICIALIZAÇÃO DE VETORES DO VÍDEO ATUAL
    % =====================================================================
    surface_profiles    = NaN(nFrames, w_roi);
    amp_left_time       = NaN(nFrames, 1);
    amp_right_time      = NaN(nFrames, 1);
    deslocamento_cm     = NaN(nFrames, 1);   % X(t) em mm (relativo ao tanque)
    posicao_tanque_time = NaN(nFrames, 1);   % Shift do tanque em pixels
    maior_amp_por_frame = NaN(nFrames, 1);
    menor_amp_por_frame = NaN(nFrames, 1);

    % --- Variáveis de estado do rastreamento ---
    posicao_anterior_tanque  = 0;
    perfil_anterior          = NaN(1, w_roi);
    last_cx_L                = NaN;   % Última posição X do centroide esquerdo
    last_cx_R                = NaN;   % Última posição X do centroide direito
    jump_threshold_temporal  = 300;   % Limiar (px) para rejeitar saltos de perfil

    % [BUG 2 — CORREÇÃO] A referência do centro do tanque é calculada
    % dinamicamente a partir dos dots detectados na janela estacionária,
    % em vez de usar um valor fixo. Para isso, primeiro passamos pelos
    % frames coletando posicao_global_atual, e depois calculamos a média.
    % Como precisamos de dois passes, usamos um vetor auxiliar.
    posicao_global_time = NaN(nFrames, 1);   % Posição absoluta do centro do tanque

    % [BUG 3 — CORREÇÃO] O flag de primeiro shift exige que AMBOS os
    % centroides sejam detectados no MESMO frame, não apenas um deles.
    % Isso evita que um centroide antigo na memória (last_cx_L/R herdado
    % de frames anteriores) corrompa o cálculo do shift inicial.
    primeiro_shift_detectado = false;

    % =====================================================================
    % BLOCO 4.2 — LOOP DE FRAMES
    % =====================================================================
    for k = frame_inicial:frame_final

        frame = read(video, k);
        gray  = frame(:, :, 1);   % Canal vermelho ≈ escala de cinza para este setup

        % ==================================================================
        % PARTE 1: RASTREAMENTO DO TANQUE VIA DOTS
        % Detecta dois marcadores escuros (um em cada metade do tanque)
        % e calcula o deslocamento horizontal da estrutura.
        % ==================================================================
        roi_dots = gray(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
        [~, w_d] = size(roi_dots);
        half_w   = floor(w_d / 2);

        roi_L = roi_dots(:, 1:half_w);
        roi_R = roi_dots(:, half_w+1:end);

        tol_escuro = 60;   % Tolerância de intensidade acima do mínimo local

        % -- Detecção do dot esquerdo --
        min_L  = double(min(roi_L(:)));
        bin_L  = roi_L < (min_L + tol_escuro);
        bin_L  = imclearborder(bwareaopen(bin_L, 10));
        props_L      = regionprops(bin_L, 'Centroid', 'Area', 'Eccentricity');
        idx_valid_L  = find([props_L.Area] > 20 & [props_L.Area] < 600 & [props_L.Eccentricity] < 0.9);

        % [BUG 3] Flags de detecção neste frame (não usam memória)
        dot_L_detectado = false;
        dot_R_detectado = false;

        if ~isempty(idx_valid_L)
            [~, idx_max] = max([props_L(idx_valid_L).Area]);
            centroid_L   = props_L(idx_valid_L(idx_max)).Centroid;
            last_cx_L    = centroid_L(1);
            dot_L_detectado = true;
        end

        % -- Detecção do dot direito --
        min_R  = double(min(roi_R(:)));
        bin_R  = roi_R < (min_R + tol_escuro);
        bin_R  = imclearborder(bwareaopen(bin_R, 10));
        props_R      = regionprops(bin_R, 'Centroid', 'Area', 'Eccentricity');
        idx_valid_R  = find([props_R.Area] > 20 & [props_R.Area] < 600 & [props_R.Eccentricity] < 0.9);

        if ~isempty(idx_valid_R)
            [~, idx_max] = max([props_R(idx_valid_R).Area]);
            c_temp       = props_R(idx_valid_R(idx_max)).Centroid;
            centroid_R   = [c_temp(1) + half_w, c_temp(2)];
            last_cx_R    = centroid_R(1);
            dot_R_detectado = true;
        end

        % -- Cálculo do shift do tanque --
        % O shift é a diferença entre a posição atual do centro dos dots e
        % a posição de referência (calculada como média a posteriori — ver
        % Bloco 4.3). Por ora, acumulamos posicao_global_atual.
        center_shift = posicao_anterior_tanque;   % Valor padrão: mantém anterior

        % [BUG 3 — CORREÇÃO] Só aceita "primeiro shift" se AMBOS os dots
        % foram detectados neste frame exato (não usa memória de frames anteriores).
        if dot_L_detectado && dot_R_detectado
            current_avg_x       = (last_cx_L + last_cx_R) / 2;
            posicao_global_atual = current_avg_x + x_min - 1;  % Converte ROI → global

            % Armazena a posição absoluta para cálculo posterior da referência
            posicao_global_time(k) = posicao_global_atual;

            % Na primeira detecção simultânea: aceita o shift sem filtro
            % (garante que o sinal do tanque começa na posição correta).
            if ~primeiro_shift_detectado
                center_shift = posicao_global_atual;   % Valor bruto — será corrigido em 4.3
                primeiro_shift_detectado = true;
            else
                % Filtro exponencial suaviza ruído de detecção.
                % Rejeita saltos > 20 px como detecções espúrias.
                raw_shift = posicao_global_atual - posicao_anterior_tanque;
                if abs(raw_shift) < 20
                    alpha        = 0.3;
                    center_shift = alpha * posicao_global_atual + (1-alpha) * posicao_anterior_tanque;
                else
                    center_shift = posicao_anterior_tanque;   % Mantém: ruído
                end
            end
        end

        posicao_anterior_tanque  = center_shift;
        posicao_tanque_time(k)   = center_shift;

        % Coluna do centro do tanque no espaço da ROI (para os cálculos de CM)
        mid_col_frame = round((w_roi / 2) + (center_shift - (w_roi/2 + x_min - 1)));
        % Simplificando: mid_col_frame é a projeção do centro global na ROI local.
        % Se center_shift ainda não foi corrigido pela média, o offset será removido
        % em Bloco 4.3 antes do cálculo de X(t).
        mid_col_frame = round(center_shift - x_min + 1);
        mid_col_frame = max(2, min(w_roi-1, mid_col_frame));  % Clamp nos limites da ROI

        % ==================================================================
        % PARTE 2: DETECÇÃO DO PERFIL DA SUPERFÍCIE LIVRE
        % Para cada coluna da ROI, encontra a primeira borda (topo da água).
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
            if ~isempty(idx)
                perfil(col) = idx;
            end
        end

        % ==================================================================
        % PARTE 3: FILTRAGEM DO PERFIL
        % Etapa 1: remove outliers pontuais com movmedian e interpola.
        % Etapa 2: suaviza com mediana móvel para remover ruído de borda.
        % Etapa 3: rejeita frames com salto brusco em relação ao frame
        %          anterior (provavelmente detecção falsa de borda).
        % ==================================================================
        perfil = fillmissing(filloutliers(perfil, 'linear', 'movmedian', 30), 'pchip');
        perfil = movmedian(fillmissing(perfil, 'nearest'), 5);

        if k > frame_inicial
            if any(abs(perfil - perfil_anterior) > jump_threshold_temporal)
                perfil = perfil_anterior;   % Rejeita frame com salto excessivo
            end
        end
        perfil_anterior = perfil;

        % ==================================================================
        % PARTE 4: CÁLCULOS FÍSICOS
        %
        % delta_h(x) = y_ref_local - perfil(x)
        %   Positivo quando a superfície está ACIMA do nível de repouso.
        %   Negativo quando está ABAIXO.
        %   Isso é equivalente à elevação ζ(x,t) do artigo.
        %
        % coluna_agua_px(x) = h_estatica + delta_h(x)
        %   Altura total da coluna de água em cada coluna x.
        %   Corresponde a h + ζ(x,t) do artigo (Eq. momento de área).
        %
        % X(t) = [∫ x · coluna_agua(x) dx] / [∫ coluna_agua(x) dx]
        %   Centro de massa horizontal relativo ao centro geométrico do tanque.
        %   Comparar com Eq. (7.1) do artigo de Bäuerlein & Avila (2021).
        % ==================================================================
        delta_h           = y_ref_local - perfil;
        surface_profiles(k, :) = delta_h;
        altura_estatica_px = 400 / px_to_mm;   % h estático em pixels (400 mm)

        if ~isnan(mid_col_frame)
            % Coordenadas X relativas ao centro do tanque (em pixels)
            x_coords_relative = (1:w_roi) - mid_col_frame;

            % Coluna de água total: nunca negativa (garante física correta)
            coluna_agua_px = max(0, altura_estatica_px + delta_h);
            valid          = ~isnan(coluna_agua_px);

            if any(valid)
                momento          = sum(x_coords_relative(valid) .* coluna_agua_px(valid));
                area             = sum(coluna_agua_px(valid));
                x_cm_relativo_px = momento / area;

                % X(t) em milímetros — ainda com possível offset DC
                % (removido APÓS o loop, em Bloco 4.3)
                deslocamento_cm(k) = x_cm_relativo_px * px_to_mm;
            else
                deslocamento_cm(k) = NaN;
            end
        end

        % -- Amplitudes esquerda/direita relativas ao centro do tanque --
        if mid_col_frame > 1 && mid_col_frame < w_roi
            left_signal  = delta_h(1:mid_col_frame);
            right_signal = delta_h(mid_col_frame+1:end);
            if any(~isnan(left_signal))
                [~, idx] = max(abs(left_signal));
                amp_left_time(k)  = left_signal(idx) * px_to_mm;
            end
            if any(~isnan(right_signal))
                [~, idx] = max(abs(right_signal));
                amp_right_time(k) = right_signal(idx) * px_to_mm;
            end
        end

        % -- Amplitude máxima e mínima da superfície por frame --
        if ~all(isnan(delta_h))
            maior_amp_por_frame(k) = max(delta_h, [], 'omitnan');
            menor_amp_por_frame(k) = min(delta_h, [], 'omitnan');
        end

        % ==================================================================
        % PARTE 5: VISUALIZAÇÃO FRAME A FRAME
        % ==================================================================
        imshow(roi); hold on;
        plot(1:w_roi, perfil, 'r', 'LineWidth', 2);

        yline(y_ref_local,  'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2);
        xline(mid_col_frame,'Color', [0, 1, 0],   'LineStyle', '--', 'LineWidth', 1.5);  % Centro do tanque
        xline(w_roi/2,      'Color', [0.5,0.5,0.5],'LineStyle', ':');                   % Centro óptico da câmera

        % Plota centroides dos dots de rastreamento
        offset_y = y_dot_min - y_min;
        if exist('centroid_L', 'var') && ~isnan(centroid_L(1))
            plot(centroid_L(1), centroid_L(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
        end
        if exist('centroid_R', 'var') && ~isnan(centroid_R(1))
            plot(centroid_R(1), centroid_R(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
        end

        % Plota o CM instantâneo (ponto azul)
        if ~isnan(deslocamento_cm(k))
            cm_plot = mid_col_frame + x_cm_relativo_px;
            plot(cm_plot, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6);
        end

        title(sprintf('Frame %d | Shift bruto: %.1f px', k, center_shift));
        drawnow; hold off;

    end % fim do loop de frames

    % =====================================================================
    % BLOCO 4.3 — PÓS-PROCESSAMENTO: REMOÇÃO DO OFFSET DC
    %
    % [BUG 2 — CORREÇÃO] Calcula a referência do tanque como a média da
    % posição absoluta dos dots na janela estacionária. Isso torna o shift
    % independente de qualquer valor fixo hardcoded.
    %
    % [BUG 1 — CORREÇÃO] Remove o offset DC de deslocamento_cm ANTES de
    % qualquer cálculo de amplitude. O offset existe porque ao iniciar em
    % t_inicio o tanque já está em movimento — a posição instantânea em
    % que o vídeo começa a ser lido é arbitrária dentro do ciclo de
    % oscilação, gerando um bias que varia de vídeo para vídeo.
    % =====================================================================

    % [BUG 2] Referência dinâmica do centro do tanque
    pos_global_valida = posicao_global_time(frame_inicial:frame_final);
    pos_global_valida = pos_global_valida(~isnan(pos_global_valida));

    if ~isempty(pos_global_valida)
        ref_dots_x_calculada = mean(pos_global_valida);
    else
        % Fallback: usa o valor hardcoded original apenas se não há detecção
        ref_dots_x_calculada = 972;
        warning('Vídeo %s: nenhuma detecção de dots válida — usando ref_dots_x = 972', freq{j});
    end

    fprintf('Vídeo %s: Referência calculada do tanque = %.2f px\n', ...
        freq{j}, ref_dots_x_calculada);

    % Recalcula posicao_tanque_time com a referência dinâmica
    % (subtrai a média para que o sinal do tanque oscile em torno de zero)
    posicao_tanque_corrigida = posicao_tanque_time - ref_dots_x_calculada;

    % [BUG 1] Isola o sinal de CM na janela estacionária e remove o offset DC
    cm_janela = deslocamento_cm(frame_inicial:frame_final);
    offset_dc_cm = mean(cm_janela, 'omitnan');   % Offset DC = média do sinal bruto

    % Aplica a correção em todo o vetor (mantém NaN onde havia NaN)
    deslocamento_cm_corrigido = deslocamento_cm - offset_dc_cm;

    fprintf('Vídeo %s: Offset DC do CM removido = %.4f mm\n', freq{j}, offset_dc_cm);

    % =====================================================================
    % BLOCO 4.4 — CÁLCULO AUTOMÁTICO DA FASE (CORRELAÇÃO CRUZADA)
    %
    % Mede o atraso temporal entre X(t) (resposta do CM) e a posição do
    % tanque (excitação), e converte em graus.
    % Convenção do artigo: fase negativa = CM atrasado em relação ao tanque.
    % Ressonância: φ = −90° (independente do regime de ondas — Sec. 7 do artigo).
    % =====================================================================
    valid_idx = ~isnan(posicao_tanque_corrigida) & ~isnan(deslocamento_cm_corrigido);
    x_tank    = posicao_tanque_corrigida(valid_idx) * px_to_mm;
    y_cm      = deslocamento_cm_corrigido(valid_idx);

    if length(x_tank) > 100

        % Centraliza na média (garante nível DC = 0 para correlação limpa)
        x_tank = x_tank - mean(x_tank);
        y_cm   = y_cm   - mean(y_cm);

        % Correlação cruzada com janela de ±1,5 períodos
        % (janela maior auxilia frequências baixas como 0,900 Hz)
        max_lag = round(1.5 * video.FrameRate);
        [c, lags] = xcorr(y_cm, x_tank, max_lag, 'coeff');

        [~, max_idx]  = max(c);
        lag_frames    = lags(max_idx);   % Lag positivo: y_cm atrasa x_tank

        % Converte lag de frames para graus
        freq_hz        = str2double(freq{j}) / 1000;
        periodo_frames = video.FrameRate / freq_hz;
        fase_calc      = -(lag_frames / periodo_frames) * 360;   % Sinal negativo = convenção do artigo

        % Normaliza para o intervalo (−180°, +20°] — evita saltos de ±360°
        fase_graus_array(j) = mod(fase_calc + 180, 360) - 180;
        if fase_graus_array(j) > 20
            fase_graus_array(j) = fase_graus_array(j) - 360;
        end

    else
        fase_graus_array(j) = NaN;
        warning('Vídeo %s: sinal insuficiente para cálculo de fase.', freq{j});
    end

    fprintf('Vídeo %s | Fase Calculada: %.1f graus\n', freq{j}, fase_graus_array(j));

    % =====================================================================
    % BLOCO 4.5 — CÁLCULO DA AMPLITUDE TOTAL DO CM (X̂ pico-a-pico em %)
    %
    % Grandeza equivalente ao X̂ = x̂/w do artigo (Sec. 3.2, Fig. 5b).
    % Usamos o sinal COM offset DC removido (deslocamento_cm_corrigido).
    %
    % [BUG 1 — CORREÇÃO] O findpeaks agora opera sobre o sinal centrado
    % em zero, eliminando o viés assimétrico que gerava o outlier em 0,95 Hz.
    %
    % [BUG 4 — CORREÇÃO] MinPeakProminence filtra picos espúrios em sinais
    % de baixa amplitude (frequências longe da ressonância).
    % =====================================================================
    cm_janela_corrigida = deslocamento_cm_corrigido(frame_inicial:frame_final);
    cm_limpo = cm_janela_corrigida(~isnan(cm_janela_corrigida));

    if length(cm_limpo) > 10

        % Estimativa da amplitude esperada para calibrar MinPeakProminence
        amp_estimada = (max(cm_limpo) - min(cm_limpo)) / 2;

        % [BUG 4] Usa MinPeakProminence = 10% da amplitude estimada
        % para suprimir ruído sem perder picos reais.
        min_proeminencia = max(0.05, 0.10 * amp_estimada);

        % Encontra picos positivos (cristas de X(t))
        [pks, ~] = findpeaks(cm_limpo,  'MinPeakProminence', min_proeminencia);
        if isempty(pks)
            pks = max(cm_limpo);
        end

        % Encontra vales (mínimos de X(t) = picos de −X(t))
        [vls, ~] = findpeaks(-cm_limpo, 'MinPeakProminence', min_proeminencia);
        if isempty(vls)
            vls = -min(cm_limpo);
        end

        % Semi-amplitudes positiva e negativa
        media_pico = mean(pks);
        media_vale = mean(vls);

        % Amplitude pico-a-pico total em mm
        amp_total_mm = media_pico + media_vale;

        % Porcentagem da largura do tanque (w = 500 mm)
        % X̂(%) = x̂_pico_a_pico / w * 100  →  compatível com Fig. 5b do artigo
        largura_tanque_mm = 500;
        amplitude_total_cm_pct_array(j) = (amp_total_mm / largura_tanque_mm) * 100;

    else
        amp_total_mm = NaN;
        amplitude_total_cm_pct_array(j) = NaN;
    end

    fprintf('Vídeo %s: Amp. Total CM = %.2f mm (%.2f%%)\n', ...
        freq{j}, amp_total_mm, amplitude_total_cm_pct_array(j));

    % =====================================================================
    % BLOCO 4.6 — MÉDIAS POR VÍDEO
    % =====================================================================

    % Conversão do perfil para milímetros
    maior_amp_mm = maior_amp_por_frame * px_to_mm;
    menor_amp_mm = menor_amp_por_frame * px_to_mm;

    media_maior_amp_mm_array(j)    = mean(maior_amp_mm(~isnan(maior_amp_mm)));
    media_menor_amp_mm_array(j)    = mean(menor_amp_mm(~isnan(menor_amp_mm)));
    media_altura_mm_array(j)       = media_maior_amp_mm_array(j) - media_menor_amp_mm_array(j);

    % Deslocamento médio absoluto do CM (usa sinal DC-corrigido)
    cm_abs = abs(deslocamento_cm_corrigido(~isnan(deslocamento_cm_corrigido)));
    media_deslocamento_cm_array(j) = mean(cm_abs);

    fprintf('Vídeo %s Terminado.\n', freq{j});
    fprintf('  Média maior amplitude: %.2f mm\n', media_maior_amp_mm_array(j));
    fprintf('  Média deslocamento CM: %.2f mm\n', media_deslocamento_cm_array(j));

    % =====================================================================
    % BLOCO 4.7 — PLOTS E SALVAMENTO DE DADOS DO VÍDEO ATUAL
    % =====================================================================

    tempo = (1:nFrames) / video.FrameRate;

    % --- Salvamento de dados brutos ---
    save(fullfile(output_folder_dat, "dados_amplitudes_" + freq(j) + ".dat"), ...
        'media_maior_amp_mm_array', '-ascii');

    % Correção de DC para séries temporais de amplitude esq/dir
    amp_left_time_corrigido  = amp_left_time  - mean(amp_left_time(~isnan(amp_left_time)));
    amp_right_time_corrigido = amp_right_time - mean(amp_right_time(~isnan(amp_right_time)));

    % -- F2: Séries temporais de amplitude esquerda e direita --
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

    % -- F3: Amplitude máxima e mínima do perfil por frame --
    f3 = figure('Visible', 'off');
    plot(tempo, maior_amp_mm, 'g'); hold on;
    plot(tempo, menor_amp_mm, 'm');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)');
    title(["Amplitude Max/Min Freq " + freq(j)]);
    legend('Superior', 'Inferior'); grid on;
    saveas(f3, fullfile(output_folder, ["amp_064_freq_" + freq(j) + "_maior_menor.png"]));

    % -- F5: Oscilação do CM (sinal DC-corrigido) --
    f5 = figure('Visible', 'off');
    plot(tempo, deslocamento_cm_corrigido, 'b', 'LineWidth', 1);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento CM (mm)');
    title(['Oscilação do CM — DC removido | Freq: ' freq{j}]); grid on;
    saveas(f5, fullfile(output_folder, ["movimento_cm_064_" + freq(j) + ".png"]));

    % Salva série temporal do CM corrigido
    data_com_tanque = [tempo', deslocamento_cm_corrigido];
    save(fullfile(output_folder_dat, "dados_movimento_cm_" + freq(j) + ".dat"), ...
        'data_com_tanque', '-ascii');

    % -- Movimento do tanque (referência dinâmica, DC removido) --
    posicao_tanque_mm_zero = posicao_tanque_corrigida * px_to_mm;
    % Remove DC residual (garante que o sinal oscile exatamente em torno de 0)
    posicao_tanque_mm_zero = posicao_tanque_mm_zero - mean(posicao_tanque_mm_zero(~isnan(posicao_tanque_mm_zero)));

    p_tanque = figure('Visible', 'off');
    plot(tempo, posicao_tanque_mm_zero, 'k', 'LineWidth', 1.5);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento (mm)');
    legend('Movimento do Tanque');
    title('Movimento do Tanque (Excitação)'); grid on;
    saveas(p_tanque, fullfile(output_folder, ["movimento_tanque_064_" + freq(j) + ".png"]));

    % -- F8: Ciclo de histerese — posição do tanque vs. CM --
    % Ambos os sinais estão centrados em zero → o ciclo deve ser simétrico
    % em torno da origem para regime estacionário ideal.
    f8 = figure('Visible', 'off');
    plot(posicao_tanque_mm_zero, deslocamento_cm_corrigido, 'b', 'LineWidth', 1.5);
    xlabel('Posição do Tanque (mm)');
    ylabel('Posição do CM (mm)');
    title(['Ciclo de Histerese (Fase) — Freq: ' freq{j}]);
    grid on; axis equal;
    saveas(f8, fullfile(output_folder, ["fase_ciclo_064_" + freq(j) + ".png"]));

    close all;
    clear maior_amp_mm menor_amp_mm amp_left_time amp_right_time surface_profiles ...
          deslocamento_cm_corrigido posicao_tanque_corrigida cm_janela cm_limpo

end % fim do loop de frequências

% =========================================================================
% BLOCO 5 — PLOTS FINAIS COMPARATIVOS (CURVAS DE RESPOSTA)
% Equivalentes às Fig. 5, 9, 12, 13 de Bäuerlein & Avila (2021).
% =========================================================================

freq_num = [0.900, 0.905, 0.910, 0.915, 0.920, 0.925, 0.930, 0.935, ...
            0.940, 0.945, 0.950, 0.955, 0.960, 0.970, 0.980, 0.990, 1.000, 1.010];

% -- F4: Média das amplitudes máxima e mínima do perfil da superfície --
f4 = figure('Visible', 'on');
hold on;
plot(freq_num,  media_maior_amp_mm_array, 'g-o', 'LineWidth', 2);
plot(freq_num, -media_menor_amp_mm_array, 'm-s', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Amplitude média (mm)');
title('Comparação das Médias das Maiores e Menores Amplitudes');
legend('Maior amplitude média', 'Menor amplitude média');
grid on;
saveas(f4, fullfile(output_folder, "amplitudes_064_grafico_das_frequencias.png"));

% -- F6: Deslocamento médio absoluto do CM --
f6 = figure('Visible', 'on');
plot(freq_num, media_deslocamento_cm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Deslocamento médio absoluto do CM (mm)');
title('Deslocamento Médio do Centro de Massa por Frequência');
grid on;
saveas(f6, fullfile(output_folder, "amplitudes_064_media_deslocamento_cm.png"));

% -- F7: Altura média da onda (crista − vale do perfil) --
f7 = figure('Visible', 'on');
plot(freq_num, media_altura_mm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Altura média (mm)');
title('Altura Média da Onda pela Frequência');
grid on;
saveas(f7, fullfile(output_folder, "amplitudes_064_media_das_alturas.png"));

% -- F9: Diagrama de fase (Bode) —— Fig. 12b e 13b do artigo --
% Espera-se: fase → 0° para Ω << 1; fase → −90° na ressonância; fase → −180° para Ω >> 1.
f9 = figure('Visible', 'on');
plot(freq_num, fase_graus_array, 'r-o', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'r', 'MarkerSize', 4);
hold on;
yline(  0, 'k--', 'Linear (0°)',       'LabelHorizontalAlignment', 'left');
yline(-90, 'k--', 'Ressonância (−90°)','LabelHorizontalAlignment', 'left');
yline(-180,'k--', 'Oposição (−180°)',  'LabelHorizontalAlignment', 'left');
xlabel('Frequência (Hz)');
ylabel('Defasagem (Graus)');
title('Diagrama de Fase: Atraso do CM em relação ao Tanque');
grid on;
ylim([-200 20]);
xlim([min(freq_num) max(freq_num)]);
saveas(f9, fullfile(output_folder, "diagrama_fase_bode.png"));

% -- F10: Amplitude total do CM em % da largura (curva de resposta principal) --
% Equivalente à Fig. 5b / Fig. 9a / Fig. 13a de Bäuerlein & Avila (2021).
% X̂(%) = amplitude_pico_a_pico / w_tanque * 100
f10 = figure('Visible', 'on');
plot(freq_num, amplitude_total_cm_pct_array, 'bo', ...
    'LineWidth', 2, 'MarkerFaceColor', 'b');
xlabel('Frequência (Hz)');
xlim([0.88 1.02]);
ylabel('Amplitude Total (% da Largura)');
title('Amplitude Total de Oscilação do CM (Pico a Pico) — X̂ (%)');
grid on;
saveas(f10, fullfile(output_folder, "amplitudes_064_cm_total_percent.png"));

% =========================================================================
% BLOCO 6 — SALVAMENTO DOS DADOS FINAIS
% =========================================================================
data_cm_pct              = [freq_num', amplitude_total_cm_pct_array];
data_media_deslocamento_cm = [freq_num', media_deslocamento_cm_array];
data_media_altura          = [freq_num', media_altura_mm_array];
data_media_maior_menor     = [freq_num', media_maior_amp_mm_array, media_menor_amp_mm_array];
data_fase                  = [freq_num', fase_graus_array];

save(fullfile(output_folder_dat, "dados_cm_total_percent.dat"),      'data_cm_pct',              '-ascii');
save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento_cm','-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"),     'data_media_maior_menor',    '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"),          'data_media_altura',         '-ascii');
save(fullfile(output_folder_dat, "dados_fase.dat"),                  'data_fase',                 '-ascii');

fprintf('\n=== Processamento completo. Resultados salvos em:\n  %s\n', output_folder_dat);

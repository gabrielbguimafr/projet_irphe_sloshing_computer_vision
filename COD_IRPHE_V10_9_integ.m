% =========================================================================
% COD_IRPHE_V10_3.m
% Análise de sloshing por visão computacional
%
% V10.3 — Margem interna de parede + consistência temporal por coluna
%
% Correções em relação ao V10:
%   V10.3-A: margem_parede_px — nas N colunas internas de cada parede,
%            a detecção é deliberadamente apagada (→ NaN) e o perfil é
%            reconstruído por interpolação espacial a partir das colunas
%            interiores válidas. Isso elimina a aberração gerada pelo
%            gradiente vertical da parede de vidro/acrílico.
%   V10.3-B: consistência temporal por COLUNA — além do check global de
%            jump_threshold, cada coluna individualmente é comparada com
%            o frame anterior. Colunas que saltaram mais de max_salto_col
%            são revertidas antes do filtro espacial, evitando que um
%            único pico contamine as colunas vizinhas via interpolação.
%
% Bugs corrigidos no V10 (mantidos):
%   Bug 1 — denominador dinâmico no cálculo do CM.
%   Bug 2 — paredes rastreadas dinamicamente via dots.
%   Bug 3 — detecção por gradiente do canal V (brilho HSV).
%
% Autor: Gabriel — V10, Abril 2025
% =========================================================================

clear all; close all;

% =========================================================================
% BLOCO 0 — PARÂMETROS QUE O USUÁRIO DEVE VERIFICAR/AJUSTAR
% =========================================================================

MOSTRAR_FRAMES = false;

% --- Modo de detecção da superfície livre ---
% 'hsv'   → gradiente do canal V (brilho HSV) — recomendado para este setup
% 'canny' → Canny original do V9.2 — fallback / comparação
MODO_DETECCAO = 'hsv';

% --- Calibração das paredes por OFFSET (sistema novo V10.4) ---
%
% Lógica: os dots de rastreamento definem o centro do tanque em cada frame.
% A posição de cada parede interna é constante no referencial do tanque,
% ou seja: offset_L e offset_R (em px, do centro até cada parede) são
% constantes ao longo do vídeo.
%
% Fluxo:
%   CALIBRAR_PAREDES = true  → abre um frame interativo. Clique na borda
%     INTERNA da parede esquerda, depois na direita. Os offsets são
%     calculados em relação ao mid_col daquele frame e salvos em .mat.
%   CALIBRAR_PAREDES = false → carrega os offsets do .mat (se existir)
%     ou usa os valores default abaixo.
%
% Os offsets são negativos para a parede esquerda (está à esquerda do
% centro) e positivos para a parede direita.
CALIBRAR_PAREDES = false;   % mude para false após a primeira calibração

% Offsets default (px do centro até cada parede interna).
% Usados apenas se o .mat não existir e CALIBRAR_PAREDES = false.
% Sinal: esquerda é negativo, direita é positivo.
offset_L_default = -586;   % ajuste com base na geometria do seu setup
offset_R_default =  574;

% Margem de proteção (px) dentro de cada parede calibrada.
% Pequena (5-10 px) apenas para lidar com o menisco na parede de vidro.
margem_parede_px = 8;

% --- Visualização ---
VIS_COLORIDA = true;
alpha_vis    = 0.55;

% =========================================================================
% CALIBRAÇÃO POR DECAIMENTO
% Usa um vídeo onde o motor é ligado e depois parado para calibrar
% y_ref_local e o centro do tanque em repouso (ref_centro_global).
%
% RECALIBRAR = true  → chama calibrar_por_decaimento e salva .mat
% RECALIBRAR = false → carrega .mat salvo (mais rápido no dia-a-dia)
% =========================================================================
RECALIBRAR = false;    % rode com true para regerar o .mat após corrigir parâmetros; depois pode voltar para false

% Vídeo de decaimento usado para calibração
video_decaimento = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\064_1465_1030d.mp4';

% Instante (s) em que o motor para no vídeo de decaimento
t_motor_para = 20.0;

% Instante (s) a partir do qual o líquido está em repouso completo.
% Setamos um valor grande para FORÇAR o uso dos últimos n_frames_calib frames
% do vídeo (momentos finais = linha d'água quase estática + hexapod na posição
% neutra). A função `calibrar_por_decaimento` faz o clamp automaticamente
% para `floor(vid.Duration*fs) - n_frames_calib`.
t_repouso = 9999;

% --- Limite vertical da busca (superfície ABAIXO dos dots no setup 1465) ---
% No setup 1465 a superfície em repouso fica em torno de y ≈ 332 px da ROI
% (h_roi = 686). Os dots ocupam rows ~140-240. O fundo escuro do tanque
% começa em torno de row ~549. A busca cobre [y_dot_max - y_min + 20,
% y_max_busca_ativo], i.e. abaixo dos dots e acima do fundo escuro.
%
% Equivalente ao V10_9.m antigo (h_roi=807): default 620, override 547 nas
% freqs próximas à ressonância. Como o novo y_min subiu 121 px, os limites
% equivalentes ficam 620-121=499 (default) e 547-121=426 (override).
y_max_busca_roi = 630;

% Limite vertical por frequência (opcional, herdado do V10_9).
% Frequências nesta tabela substituem y_max_busca_roi para aquela freq.
% Útil quando o fundo escuro do tanque atrai o perfil em algumas gravações
% (tipicamente próximo da ressonância, onde a amplitude do sloshing é alta
% e o gradiente do fundo compete com o da superfície).
% Formato: {'freq_string', y_max_em_px_da_ROI; ...}
% Frequências não listadas usam o default y_max_busca_roi.
y_max_busca_freq = {
    '0900', 555;
    '0910', 555;
    '0920', 555;
    '0930', 555;
    '0940', 555;
    '0950', 555;
    '0960', 555;
};

% --- Dimensões físicas do tanque ---
w_tanque_mm  = 500;
h_agua_mm    = 146.5;

dist_dots_mm = NaN;   % distância real entre dots (mm) — preencha se souber
y_ref_override = NaN; % sobrescrita manual de y_ref_local (px na ROI)

% =========================================================================
% BLOCO 1 — CONFIGURAÇÕES GLOBAIS DE ROI E CAMINHOS
% =========================================================================

% --- ROI principal (janela da superfície livre) ---
y_min = 1530;
y_max = 2336;
x_min = 170;  x_max = 1380;

w_roi = x_max - x_min + 1;   % Largura da ROI: 1081 px
h_roi = y_max - y_min + 1;   % Altura da ROI:  1011 px

% --- ROI secundária (faixa com os pontos de rastreamento) ---
y_dot_min = 1790;
y_dot_max = 1890;
x_dot_min = x_min;
x_dot_max = x_max;

% --- Paths ---
% freq = {'0900','0905','0910','0915','0920','0925','0930','0935', ...
%         '0940','0945','0950','0955','0960','0970','0980','0990','1000','1010'};
freq = {'0900','0910','0920','0930', '0940','0950','0960','0970','0980','0990',...
        '1000','1010','1030','1050','1070','1090','1110'};
% freq = {'1000d'};
output_folder     = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\imagens\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\dados_brutos\';

% =========================================================================
% BLOCO 2 — JANELAS TEMPORAIS (regime estacionário)
%         0900  0905 0910 0915 0920 0925 0930 0935 0940 0945 0950 0955 0960 0970 0980 0990 1000 1010
%         0900  0910 0920 0930 0940 0950 0960 0970 0980 0990 1000 1010 1030 1050 1070 1090 1110  
% =========================================================================
% t_inicio = [90,   90,  60,  50,  50,  50,  50,  60,  50,  60,  90,  60,  50,  40,  40,  40,  40,  40];
% t_final  = [140, 140, 110,  90,  90,  95,  95,  95,  80,  80, 140, 100,  80,  60,  60,  65,  70,  65];

%         0900  0910 0920 0930 0940 0950 0960 0970 0980 0990 1000 1010 1030 1050 1070 1090 1110
t_inicio = [40,   15,  30,  40,  40,  40,  40,  70,  70,  70,  70,  40,   5,   5,   5,   5,   5];
t_final  = [90,   60,  60,  65,  60,  60,  59, 120, 120, 120, 140,  60,  20,  30,  32,  31,  30];

% t_inicio = [10];
% t_final  = [90];
% =========================================================================
% BLOCO 3 — FREQUÊNCIA NATURAL E PRÉ-ALOCAÇÃO DOS VETORES DE RESULTADO
% =========================================================================

    % Frequência natural do modo 1 (relação de dispersão para tanque retangular):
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

% Amplitudes da superfície livre em % da largura do tanque
media_crista_pct_array        = zeros(length(freq), 1);   % ζ_crista / w * 100  (positivo)
media_vale_pct_array          = zeros(length(freq), 1);   % |ζ_vale|  / w * 100 (positivo)
media_altura_pct_array        = zeros(length(freq), 1);   % (ζ_crista + |ζ_vale|) / w * 100
px_to_mm_array                = zeros(length(freq), 1);   % calibração por vídeo
y_ref_array                   = zeros(length(freq), 1);   % linha d'água por vídeo

% =========================================================================
% BLOCO 3.5 — CALIBRAÇÃO DOS OFFSETS DE PAREDE
%
% Detecta o centro do tanque (mid_col) no frame de referência e pede
% ao usuário que clique nas bordas internas das paredes. Calcula e salva
% os offsets (px do centro até cada parede). Esses offsets são fixos no
% referencial do tanque e se aplicam a todos os frames e vídeos.
% =========================================================================

arquivo_offsets = fullfile(output_folder_dat, 'offsets_paredes.mat');

if isfile(arquivo_offsets) && ~CALIBRAR_PAREDES
    % Carrega offsets já calibrados
    load(arquivo_offsets, 'offset_L_px', 'offset_R_px', 'mid_col_calib');
    fprintf('Offsets de parede carregados: L=%+d px | R=%+d px (ref mid=%d)\n', ...
        offset_L_px, offset_R_px, mid_col_calib);

elseif CALIBRAR_PAREDES
    fprintf('\n>>> CALIBRAÇÃO DAS PAREDES (offsets) <<<\n');

    % Lê o 1º vídeo e um frame representativo com o tanque estático
    vid_cal   = VideoReader(["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\064_1465_" + freq(1) + ".mp4"]);
    fr_cal    = read(vid_cal, 5);   % frame 5: tanque ainda em repouso

    % Detecta o centro dos dots nesse frame (mesmo algoritmo da PARTE 1)
    gray_cal_full = fr_cal(:,:,1);
    roi_d_cal = gray_cal_full(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
    hw = floor(size(roi_d_cal,2)/2);

    roi_L_c = roi_d_cal(:, 1:hw);
    mn_L = double(min(roi_L_c(:)));
    bin_L = imclearborder(bwareaopen(roi_L_c < (mn_L+60), 10));
    pr_L  = regionprops(bin_L,'Centroid','Area','Eccentricity');
    vl_L  = find([pr_L.Area]>20 & [pr_L.Area]<600 & [pr_L.Eccentricity]<0.9);

    roi_R_c = roi_d_cal(:, hw+1:end);
    mn_R = double(min(roi_R_c(:)));
    bin_R = imclearborder(bwareaopen(roi_R_c < (mn_R+60), 10));
    pr_R  = regionprops(bin_R,'Centroid','Area','Eccentricity');
    vl_R  = find([pr_R.Area]>20 & [pr_R.Area]<600 & [pr_R.Eccentricity]<0.9);

    if ~isempty(vl_L) && ~isempty(vl_R)
        [~,iL] = max([pr_L(vl_L).Area]);
        [~,iR] = max([pr_R(vl_R).Area]);
        cx_L_c = pr_L(vl_L(iL)).Centroid(1);
        cx_R_c = pr_R(vl_R(iR)).Centroid(1) + hw;
        mid_global_calib = (cx_L_c + cx_R_c)/2 + x_dot_min - 1;
    else
        mid_global_calib = (x_dot_min + x_dot_max) / 2;
        warning('Dots não detectados no frame de calibração — usando centro da ROI.');
    end
    mid_col_calib = round(mid_global_calib - x_min + 1);
    fprintf('  Centro do tanque no frame de calibração: col %d (px na ROI)\n', mid_col_calib);

    % Exibe o frame da ROI e pede 2 cliques nas paredes internas
    roi_rgb_cal = fr_cal(y_min:y_max, x_min:x_max, :);
    fig_c = figure('Name', ...
        '1º clique = borda INTERNA da parede ESQUERDA  |  2º clique = borda INTERNA da parede DIREITA', ...
        'NumberTitle','off','MenuBar','none');
    imshow(roi_rgb_cal);
    hold on;
    xline(mid_col_calib, 'g--', 'LineWidth', 1.5);
    title({'Clique na borda INTERNA da parede esquerda, depois na direita'; ...
           'A linha verde é o centro detectado pelos dots'}, 'FontSize', 11);

    fprintf('  Aguardando 2 cliques na figura...\n');
    [x_clicks, ~] = ginput(2);
    close(fig_c);

    x_clicks = sort(x_clicks);   % garante ordem esq < dir
    offset_L_px = round(x_clicks(1) - mid_col_calib);   % negativo
    offset_R_px = round(x_clicks(2) - mid_col_calib);   % positivo

    fprintf('  Offsets calibrados: L=%+d px | R=%+d px\n', offset_L_px, offset_R_px);
    save(arquivo_offsets, 'offset_L_px', 'offset_R_px', 'mid_col_calib');
    fprintf('  Salvos em: %s\n\n', arquivo_offsets);

else
    % Usa valores default do BLOCO 0
    offset_L_px   = offset_L_default;
    offset_R_px   = offset_R_default;
    mid_col_calib = round(w_roi / 2);
    fprintf('Offsets de parede usando defaults: L=%+d px | R=%+d px\n', ...
        offset_L_px, offset_R_px);
end

% =========================================================================
% BLOCO 3.7 — CALIBRAÇÃO AUTOMÁTICA POR DECAIMENTO
%
% Chama calibrar_por_decaimento.m para obter:
%   y_ref_local      — posição da superfície em repouso (px na ROI)
%   ref_centro_global— posição global do centro do tanque em repouso (px)
%   px_to_mm_calib   — fator de escala calibrado (mm/px)
%
% Esses valores são fixos para todos os vídeos da sessão.
% =========================================================================
arquivo_calib = fullfile(output_folder_dat, 'calibracao_decaimento.mat');

if ~RECALIBRAR && isfile(arquivo_calib)
    load(arquivo_calib, 'y_ref_local','ref_centro_global','px_to_mm_calib');
    fprintf('Calibração carregada: y_ref=%d px | centro=%.1f px | px_to_mm=%.6f\n', ...
        y_ref_local, ref_centro_global, px_to_mm_calib);
else
    params_calib.video_path      = video_decaimento;
    params_calib.t_motor_para    = t_motor_para;
    params_calib.t_repouso       = t_repouso;
    params_calib.n_frames_calib  = 180;
    params_calib.y_min           = y_min;
    params_calib.y_max           = y_max;
    params_calib.x_min           = x_min;
    params_calib.x_max           = x_max;
    params_calib.y_dot_min       = y_dot_min;
    params_calib.y_dot_max       = y_dot_max;
    params_calib.x_dot_min       = x_dot_min;
    params_calib.x_dot_max       = x_dot_max;
    params_calib.y_max_busca     = y_max_busca_roi;
    % y_min_busca abaixo dos dots: no setup 1465 a superfície em repouso
    % fica em ROI-row ~332, então a busca começa logo após a faixa dos
    % dots (y_dot_max - y_min + 20 = 259) e vai até y_max_busca_roi (500).
    % Aqui usamos o default sem override de freq — o vídeo de decaimento
    % é de calibração estática, não está na tabela y_max_busca_freq.
    params_calib.y_min_busca     = y_dot_max - y_min + 20;
    params_calib.dist_dots_mm    = dist_dots_mm;
    params_calib.px_to_mm_fallback = 0.431034482758620;
    % Offsets das paredes (calculados em BLOCO 3.5). Restringem a detecção
    % ao interior do tanque, eliminando colunas espúrias fora das paredes.
    params_calib.offset_L_px     = offset_L_px;
    params_calib.offset_R_px     = offset_R_px;
    params_calib.margem_parede_px = margem_parede_px;
    params_calib.MOSTRAR_CALIB   = true;

    [y_ref_local, ref_centro_global, px_to_mm_calib] = ...
        calibrar_por_decaimento(params_calib);

    save(arquivo_calib, 'y_ref_local','ref_centro_global','px_to_mm_calib');
    fprintf('Calibração salva em: %s\n', arquivo_calib);
end

% =========================================================================
% BLOCO 4 — LOOP PRINCIPAL
% =========================================================================
for j = 1:length(freq)

    % =====================================================================
    % BLOCO 4.0 — ROI ADAPTATIVA POR FREQUÊNCIA
    %
    % Para 0.950 e 0.955 (zona de ressonância) usa ROI reduzida em x,
    % que elimina as aberrações causadas pela onda quase vertical.
    % Para todas as outras frequências usa a ROI padrão definida no BLOCO 1.
    %
    % A ROI dos DOTS não muda — ela precisa de cobertura total para
    % detectar os pontos de rastreamento em qualquer posição do tanque.
    % Só a ROI da superfície livre é ajustada.
    % =====================================================================
    freqs_roi_pequena = {'0950', '0955','0960','0970','0980','0990','1000','1010'};   % <-- adicione aqui outras se necessário

    if ismember(freq{j}, freqs_roi_pequena)
        % ROI reduzida: exclui as extremidades onde a onda vertical
        % gera gradientes espúrios nas colunas próximas às paredes.
        % Ajuste x_min_roi e x_max_roi com base na sua ROI menor que funcionou.
        % x_min_roi = 435;   % <-- valor da ROI menor que funcionou para ressonância
        % x_max_roi = 1535;  % <-- valor da ROI menor que funcionou para ressonância
        x_min_roi = x_min;   % <-- valor da ROI menor que funcionou para ressonância
        x_max_roi = x_max;  % <-- valor da ROI menor que funcionou para ressonância
        fprintf('  [ROI adaptativa] Frequência %s → ROI reduzida x=[%d,%d]\n', ...
            freq{j}, x_min_roi, x_max_roi);
    else
        % ROI padrão definida no BLOCO 1
        x_min_roi = x_min;
        x_max_roi = x_max;
    end

    % Dimensões da ROI ativa para este vídeo
    w_roi_ativo = x_max_roi - x_min_roi + 1;
    h_roi_ativo = y_max - y_min + 1;   % altura não muda

    % y_max_busca_ativo: usa override da tabela se disponível, senão default.
    % Mantém o sistema do V10_9 — algumas freqs (perto da ressonância) precisam
    % de limite mais apertado para o fundo escuro do tanque não atrair o perfil.
    y_max_busca_ativo = y_max_busca_roi;
    idx_ymax = find(strcmp(y_max_busca_freq(:,1), freq{j}));
    if ~isempty(idx_ymax)
        y_max_busca_ativo = y_max_busca_freq{idx_ymax, 2};
        fprintf('  [y_max filtro] Freq %s → y_max_busca = %d px (default=%d)\n', ...
            freq{j}, y_max_busca_ativo, y_max_busca_roi);
    end

    nom_video = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\064_1465_" + freq(j) + ".mp4"];
    video     = VideoReader(nom_video);
    nFrames   = floor(video.Duration * video.FrameRate);

    frame_inicial = max(1,       round(t_inicio(j) * video.FrameRate));
    frame_final   = min(nFrames, round(t_final(j)  * video.FrameRate));

    fprintf('Vídeo %s: frames %d–%d  (%.1fs–%.1fs)\n', ...
        freq{j}, frame_inicial, frame_final, t_inicio(j), t_final(j));

    % =====================================================================
    % BLOCO 4.1 — CALIBRACAO px_to_mm A PARTIR DOS DOTS
    frame_cal = read(video, 1);
    gray_cal  = frame_cal(:, :, 1);

    % Dots: usa sempre a ROI de dots original (não a ROI adaptativa)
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

    px_to_mm_video = 0.431034482758620;   % fallback consistente com BLOCO 3.7 (1465)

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
    % BLOCO 4.2 — y_ref_local: calibrado UMA UNICA VEZ nos primeiros
    % frames do 1o video (tanque em repouso garantido). A camera nao
    % se move entre videos, entao o mesmo valor e valido para todos.

    % =====================================================================
    % BLOCO 4.2 — y_ref_local e px_to_mm vindos da calibração (BLOCO 3.7)
    % Os valores são fixos para todos os vídeos da sessão — calculados
    % uma única vez a partir do vídeo de decaimento em repouso.
    % =====================================================================
    y_ref_array(j)    = y_ref_local;
    px_to_mm_video    = px_to_mm_calib;
    px_to_mm_array(j) = px_to_mm_video;
    if j == 1
        fprintf('  y_ref=%d px | px_to_mm=%.6f mm/px  [calibração por decaimento]\n', ...
            y_ref_local, px_to_mm_video);
    end

    % Altura estática e largura do tanque em pixels
    altura_estatica_px = h_agua_mm / px_to_mm_video;
    w_tanque_px        = w_tanque_mm / px_to_mm_video;

    % =====================================================================
    % BLOCO 4.3 — INICIALIZAÇÃO DE VETORES
    % =====================================================================
    surface_profiles    = NaN(nFrames, w_roi_ativo);
    amp_left_time       = NaN(nFrames, 1);
    amp_right_time      = NaN(nFrames, 1);
    deslocamento_cm     = NaN(nFrames, 1);
    posicao_tanque_time = NaN(nFrames, 1);
    posicao_global_time = NaN(nFrames, 1);
    maior_amp_por_frame = NaN(nFrames, 1);
    menor_amp_por_frame = NaN(nFrames, 1);

    posicao_anterior_tanque  = 0;
    perfil_anterior          = NaN(1, w_roi_ativo);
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
        % Aceita o primeiro shift só quando AMBOS os dots são detectados
        % no mesmo frame (evita usar centroide obsoleto da memória)
        center_shift = posicao_anterior_tanque;

        if dot_L_detectado && dot_R_detectado
            current_avg_x = (last_cx_L + last_cx_R) / 2;

            % IMPORTANTE: converte centróide para pixel GLOBAL usando x_dot_min,
            % não x_min_roi. A roi_dots sempre usa x_dot_min como origem,
            % independente de qual ROI de superfície está ativa.
            % Usar x_min_roi aqui causaria erro de ~55 px quando a ROI muda.
            posicao_global_atual = current_avg_x + x_dot_min - 1;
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

        % Coluna do centro do tanque na ROI ativa
        mid_col_frame = round(center_shift - x_min_roi + 1);
        mid_col_frame = max(2, min(w_roi_ativo-1, mid_col_frame));

        % ==================================================================
        % PARTE 2: PAREDES VIA OFFSETS CALIBRADOS + DETECÇÃO DO PERFIL
        % ==================================================================

        % Posição das paredes internas neste frame.
        % Os offsets são constantes no referencial do tanque — basta somá-los
        % ao centro atual (mid_col_frame) rastreado pelos dots.
        % Resultado: as barras ciano acompanham o tanque exatamente.
        col_L_frame = max(1,          round(mid_col_frame + offset_L_px + margem_parede_px));
        col_R_frame = min(w_roi_ativo, round(mid_col_frame + offset_R_px - margem_parede_px));

        if col_R_frame - col_L_frame < 10
            col_L_frame = max(1,          round(mid_col_frame + offset_L_px));
            col_R_frame = min(w_roi_ativo, round(mid_col_frame + offset_R_px));
        end

        col_L_parede = max(1,          round(mid_col_frame + offset_L_px));
        col_R_parede = min(w_roi_ativo, round(mid_col_frame + offset_R_px));

        % Extrai o frame RGB da ROI ativa (pode ser menor para ressonância)
        frame_roi_rgb = frame(y_min:y_max, x_min_roi:x_max_roi, :);

        if strcmp(MODO_DETECCAO, 'hsv')
            % --- Detecção por gradiente assinado do canal V (brilho HSV) ---
            %
            % A janela de busca de 150 px é DELIBERADAMENTE conservadora.
            % Uma janela maior (ex: 250) inclui gradientes da moldura do
            % tanque, reflexos e textura interna — o min(dV) encontra esses
            % falsos negativos e a detecção piora. Para o caso de run-up
            % (superfície fora da janela), o fillmissing(pchip) na PARTE 3
            % interpola a partir das colunas vizinhas corretas — não é
            % necessário alargar a janela.
            janela_busca = 150;

            hsv_roi = rgb2hsv(double(frame_roi_rgb) / 255);
            V_roi   = hsv_roi(:,:,3);

            perfil = NaN(1, w_roi_ativo);
            for col = col_L_frame:col_R_frame

                if k == frame_inicial || isnan(perfil_anterior(col))
                    ref_col = y_ref_local;
                else
                    ref_col = perfil_anterior(col);
                end

                y1 = max(5,                 round(ref_col - janela_busca));
                y2 = min(y_max_busca_ativo, round(ref_col + janela_busca));
                if y2 <= y1, continue; end

                V_win    = double(V_roi(y1:y2, col));
                V_smooth = movmean(V_win, 9);
                dV       = gradient(V_smooth);

                n_borda = min(5, floor(length(dV)/4));
                dV(1:n_borda)          = 0;
                dV(end-n_borda+1:end)  = 0;

                [grad_min, idx_local] = min(dV);
                if grad_min < -0.001
                    perfil(col) = y1 + idx_local - 1;
                end
            end

            % Máscara para visualização
            mascara_liq = false(h_roi_ativo, w_roi_ativo);
            for col = col_L_frame:col_R_frame
                if ~isnan(perfil(col))
                    row_surf = max(1, min(h_roi_ativo, round(perfil(col))));
                    mascara_liq(row_surf:min(y_max_busca_ativo,h_roi_ativo), col) = true;
                end
            end
            roi_vis = frame_roi_rgb;

        else
            % --- Modo Canny (fallback / V9.2 original) ---
            roi_gray     = gray(y_min:y_max, x_min_roi:x_max_roi);
            roi_vis      = repmat(roi_gray, [1,1,3]);
            roi_filtered = imgaussfilt(roi_gray, 2);
            bw_edges     = edge(roi_filtered, 'Canny', [0.02 0.1]);
            bw_dilated   = imdilate(bw_edges, strel('line', 5, 0));
            bw           = bwareaopen(bw_dilated, 50);

            perfil = NaN(1, w_roi_ativo);
            for col = col_L_frame:col_R_frame
                idx = find(bw(1:y_max_busca_ativo, col), 1, 'first');
                if ~isempty(idx), perfil(col) = idx; end
            end

            mascara_liq = false(h_roi_ativo, w_roi_ativo);
        end

        % ==================================================================
        % PARTE 3: FILTRAGEM ESPACIAL DO PERFIL
        %
        % Abordagem direta, idêntica ao V10_1 que funcionava para todos os
        % regimes incluindo ressonância. Os checks temporais por coluna e
        % a lógica de perfil_estavel foram removidos — eles criavam NaN
        % artificiais em detecções corretas (a superfície genuinamente
        % salta >80 px entre frames a 30 Hz perto da ressonância) e
        % propagavam erros em cascata.
        %
        % O filloutliers espacial (janela 25) é suficiente para rejeitar
        % picos isolados; o pchip reconstrói as lacunas; o movmedian(21)
        % suaviza o resultado. Só o check temporal GLOBAL é mantido: se o
        % perfil inteiro pulou mais de jump_threshold_temporal de uma vez,
        % é provável que seja um artefato global e usa-se o frame anterior.
        % ==================================================================

        % Estágio 1: rejeição de outliers espaciais
        perfil = filloutliers(perfil, 'linear', 'movmedian', 25);

        % Estágio 2: interpola lacunas NaN por PCHIP
        perfil = fillmissing(perfil, 'pchip');

        % Estágio 3: suavização final
        perfil = movmedian(perfil, 21);

        % Estágio 4: consistência temporal global
        if k > frame_inicial
            desvio_max = max(abs(perfil - perfil_anterior), [], 'omitnan');
            if desvio_max > jump_threshold_temporal
                perfil = perfil_anterior;
            end
        end

        % Estágio 5: mascara o perfil fora das paredes.
        % O fillmissing(pchip) extrapola para além das paredes, fazendo a
        % linha vermelha ultrapassar a linha ciano na visualização.
        % Forçamos NaN fora de [col_L_frame, col_R_frame] para que o perfil
        % exibido e o delta_h calculado respeitem exatamente os limites do tanque.
        perfil(1:col_L_frame-1)    = NaN;
        perfil(col_R_frame+1:end)  = NaN;

        perfil_anterior = perfil;

        % ==================================================================
        % PARTE 4: CÁLCULO DO CENTRO DE MASSA (Bug 1 corrigido)
        %
        % delta_h = y_ref_local - perfil
        %   Positivo: superfície acima do repouso (crista)
        %   Negativo: superfície abaixo do repouso (vale)
        %
        % Centro de massa horizontal (momento de área):
        %   X(t) = Σ(xi · coluna_i) / Σ(coluna_i_estática)
        %
        % Bug 1 corrigido: o denominador usa APENAS as colunas dentro das
        % paredes do tanque (col_L_frame:col_R_frame), não toda a ROI.
        % Isso garante que a normalização seja pela largura real do tanque,
        % consistente com a eq. (7.1) do artigo de Bäuerlein & Avila (2021).
        % ==================================================================
        delta_h = y_ref_local - perfil;   % ζ em pixels
        surface_profiles(k, :) = delta_h;

        if ~isnan(mid_col_frame)
            % Coordenadas X relativas ao centro do tanque (pixels)
            x_coords_relative = (1:w_roi_ativo) - mid_col_frame;

            % Coluna de água total: usada para a soma ponderada
            coluna_agua_px = max(0, altura_estatica_px + delta_h);

            % Apenas as colunas dentro das paredes entram na integral
            valid = ~isnan(coluna_agua_px);
            valid(1:col_L_frame-1)   = false;   % exclui fora da parede esquerda
            valid(col_R_frame+1:end) = false;   % exclui fora da parede direita

            if any(valid)
                % Bug 1 — denominador dinâmico: n_cols_ativas × h_est
                n_cols_ativas    = sum(valid);
                denominador_frame = n_cols_ativas * altura_estatica_px;

                % Numerador: momento de área
                momento = sum(x_coords_relative(valid) .* coluna_agua_px(valid));

                x_cm_relativo_px = momento / denominador_frame;
                deslocamento_cm(k) = x_cm_relativo_px * px_to_mm_video;
            else
                deslocamento_cm(k) = NaN;
            end
        end

        % Amplitudes esquerda/direita relativas ao centro do tanque
        if mid_col_frame > 1 && mid_col_frame < w_roi_ativo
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
        % PARTE 5: VISUALIZAÇÃO FRAME A FRAME (controlada por MOSTRAR_FRAMES)
        % ==================================================================
        if MOSTRAR_FRAMES
            if VIS_COLORIDA && strcmp(MODO_DETECCAO, 'hsv')
                % Visualização: âmbar translúcido sobre textura original
                mascara_d = double(mascara_liq);
                R_bg = double(frame_roi_rgb(:,:,1));
                G_bg = double(frame_roi_rgb(:,:,2));
                B_bg = double(frame_roi_rgb(:,:,3));
                % Blend: líquido → âmbar [255 180 0], ar → textura escurecida
                canal_R = alpha_vis*255*mascara_d + (1-alpha_vis)*R_bg;
                canal_G = alpha_vis*180*mascara_d + (1-alpha_vis)*G_bg;
                canal_B = alpha_vis*  0*mascara_d + (1-alpha_vis)*B_bg;
                img_vis = uint8(cat(3, canal_R, canal_G, canal_B));
            % Parede interna calibrada (azul) e limite da zona de detecção (ciano)
            % Azul  = borda interna exata da parede (clicada na calibração)
            % Ciano = início da detecção (parede + margem de menisco)
            if col_L_parede >= 1 && col_L_parede <= w_roi_ativo
                img_vis(:, col_L_parede, 1) = 80;
                img_vis(:, col_L_parede, 2) = 180;
                img_vis(:, col_L_parede, 3) = 255;
            end
            if col_R_parede >= 1 && col_R_parede <= w_roi_ativo
                img_vis(:, col_R_parede, 1) = 80;
                img_vis(:, col_R_parede, 2) = 180;
                img_vis(:, col_R_parede, 3) = 255;
            end
            if col_L_frame >= 1 && col_L_frame <= w_roi_ativo
                img_vis(:, col_L_frame, 1) = 0;
                img_vis(:, col_L_frame, 2) = 220;
                img_vis(:, col_L_frame, 3) = 220;
            end
            if col_R_frame >= 1 && col_R_frame <= w_roi_ativo
                img_vis(:, col_R_frame, 1) = 0;
                img_vis(:, col_R_frame, 2) = 220;
                img_vis(:, col_R_frame, 3) = 220;
            end
                imshow(img_vis); hold on;
            else
                roi_show = gray(y_min:y_max, x_min_roi:x_max_roi);
                imshow(roi_show); hold on;
                xline(col_L_frame, 'Color', [0.3 0.8 1], 'LineWidth', 1.5);
                xline(col_R_frame, 'Color', [0.3 0.8 1], 'LineWidth', 1.5);
            end

            plot(1:w_roi_ativo, perfil, 'r', 'LineWidth', 2);
            yline(y_ref_local,  'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2);
            xline(mid_col_frame,'Color', [0, 1, 0],    'LineStyle', '--', 'LineWidth', 1.5);
            xline(w_roi_ativo/2,'Color', [0.5,0.5,0.5],'LineStyle', ':');
            % Centro calibrado em repouso (ref_centro_global) — referência
            % estática para julgar visualmente se o tanque está oscilando
            % simétrico ou enviesado. Magenta pálido pontilhado para não poluir.
            centro_calib_roi = ref_centro_global - x_min_roi + 1;
            if centro_calib_roi >= 1 && centro_calib_roi <= w_roi_ativo
                xline(centro_calib_roi, 'Color', [1, 0.5, 1], ...
                      'LineStyle', ':', 'LineWidth', 0.8);
            end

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

            title(sprintf('Frame %d | y\\_ref=%d | L=%d R=%d | modo=%s', ...
                k, y_ref_local, col_L_frame, col_R_frame, MODO_DETECCAO));
            drawnow; hold off;
        end

    end % fim do loop de frames

    % =====================================================================
    % BLOCO 4.5 — REMOCAO DO OFFSET DC

    % Referencia do tanque: posicao media dos dots na janela estacionaria
    pos_global_valida = posicao_global_time(frame_inicial:frame_final);
    pos_global_valida = pos_global_valida(~isnan(pos_global_valida));

    % Posição de repouso do tanque: vem da calibração por decaimento.
    % Isso corrige o desalinhamento da linha verde que oscilava mais
    % para um lado — a referência agora é o centro real em repouso.
    ref_dots_x_calculada = ref_centro_global;
    fprintf('  ref_dots_x (calibração): %.2f px\n', ref_dots_x_calculada);

    % Posição do tanque em mm, centrada em zero
    posicao_tanque_corrigida = posicao_tanque_time - ref_dots_x_calculada;
    posicao_tanque_mm_zero   = posicao_tanque_corrigida * px_to_mm_video;
    posicao_tanque_mm_zero   = posicao_tanque_mm_zero - mean(posicao_tanque_mm_zero(~isnan(posicao_tanque_mm_zero)));

    % Offset DC: media do CM na janela estacionaria
    cm_janela   = deslocamento_cm(frame_inicial:frame_final);
    offset_dc   = mean(cm_janela, 'omitnan');
    deslocamento_cm_corrigido = deslocamento_cm - offset_dc;

    fprintf('  Offset DC CM removido: %.4f mm | ref_dots_x: %.2f px\n', ...
        offset_dc, ref_dots_x_calculada);

    % =====================================================================
    % BLOCO 4.6 — CALCULO DA FASE
    % Regressao senoidal: x_cm(t) = A*cos(wt) + B*sin(wt)
    % Fase = atan2(-B, A) + 180 graus (correcao de convencao de sinal).
    % Convencao: 0 graus = CM em fase com tanque; -90 graus = ressonancia.
    % freq{j} representa Ω adimensional (ex: '0900' = Ω=0.900).
    % A frequência real de excitação é Ω × f1_hz.
    Omega_adim    = str2double(freq{j}) / 1000;
    freq_hz_atual = Omega_adim * f1_hz;          % Hz real de excitação
    omega_atual   = 2 * pi * freq_hz_atual;       % rad/s real

    valid_idx = frame_inicial:frame_final;
    valid_idx = valid_idx(~isnan(deslocamento_cm_corrigido(valid_idx)) & ...
                          ~isnan(posicao_tanque_mm_zero(valid_idx)));

    if length(valid_idx) > round(2 * video.FrameRate)
        t_local  = (valid_idx - valid_idx(1))' / video.FrameRate;   % s, começa em 0
        y_cm_fit = deslocamento_cm_corrigido(valid_idx);

        % Remove tendência linear residual
        y_cm_fit = detrend(y_cm_fit);

        % Regressão senoidal: y_cm = A*cos(ωt) + B*sin(ωt)
        % φ = atan2(-B, A) = atraso de fase do CM
        C_mat = [cos(omega_atual * t_local), sin(omega_atual * t_local)];
        coefs = C_mat \ y_cm_fit;
        A_fit = coefs(1);
        B_fit = coefs(2);

        fase_rad = atan2(-B_fit, A_fit);    % atraso: negativo = CM atrasado
        fase_graus_array(j) = rad2deg(fase_rad);

        fase_graus_array(j) = fase_graus_array(j) + 180;
        if fase_graus_array(j) > 180,  fase_graus_array(j) = fase_graus_array(j) - 360; end
        if fase_graus_array(j) <= -180, fase_graus_array(j) = fase_graus_array(j) + 360; end
    else
        fase_graus_array(j) = NaN;
    end

    fprintf('  Fase: %.1f graus\n', fase_graus_array(j));

    % =====================================================================
    % BLOCO 4.7 — AMPLITUDE DO CM: X_hat = semi-amplitude / w
    % X_hat(%) = media(picos_pos + picos_neg)/2 / w_tanque * 100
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

        % Semi-amplitude média
        x_hat_mm = (x_hat_semi_pos + x_hat_semi_neg) / 2;

        % X_hat(%) = semi-amplitude / largura do tanque * 100
        amplitude_total_cm_pct_array(j) = (x_hat_mm / w_tanque_mm) * 100;
    else
        x_hat_mm = NaN;
        amplitude_total_cm_pct_array(j) = NaN;
    end

    fprintf('  X_hat semi = %.2f mm  ->  X_hat = %.2f%%\n', x_hat_mm, amplitude_total_cm_pct_array(j));

    % =====================================================================
    % BLOCO 4.8 — MEDIAS POR VIDEO (cristas, vales, CM)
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

    % Normaliza pela largura do tanque → ζ/w (%)
    %   Cristas: positivo (superfície acima do repouso)
    %   Vales: valor absoluto (superfície abaixo do repouso, salvo como positivo para o plot)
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

    % F3: Série temporal de cristas e vales da superfície em ζ/w (%)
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
    save(fullfile(output_folder_dat, "dados_movimento_tanque_" + freq(j) + ".dat"), ...
        'posicao_tanque_mm_zero', '-ascii');

    close all;
    clear maior_amp_mm menor_amp_mm amp_left_time amp_right_time surface_profiles ...
          deslocamento_cm deslocamento_cm_corrigido posicao_tanque_mm_zero cm_janela cm_limpo;

end % fim do loop de frequências

% =========================================================================
% BLOCO 5 — PLOTS FINAIS COMPARATIVOS
% Eixo X: freq_num = Omega (0.900–1.010, normalizado pela frequência natural)
% =========================================================================

% freq_num = [0.900, 0.905, 0.910, 0.915, 0.920, 0.925, 0.930, 0.935, ...
%             0.940, 0.945, 0.950, 0.955, 0.960, 0.970, 0.980, 0.990, 1.000, 1.010];

% Ω adimensional para o eixo X: freq_string/1000 já é Ω (ex: '0900' → 0.900)
freq_num = cellfun(@(f) str2double(f)/1000, freq);

% F4: Curva de resposta da superfície livre
%     Eixo Y: ζ/w (%)  — cristas e vales (magnitudes)
%     Eixo X: Ω (adimensional)
% -------------------------------------------------------------------------
f4 = figure('Visible', 'on');
hold on;
plot(freq_num, media_crista_pct_array, 'g-^', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'g', 'MarkerSize', 6, 'DisplayName', 'Cristas');
plot(freq_num, media_vale_pct_array,   'm-v', 'LineWidth', 1.5, ...
    'MarkerFaceColor', 'm', 'MarkerSize', 6, 'DisplayName', 'Vales');
xlabel('Frequência adimensional  Ω = f / f_1');
ylabel('Amplitude  ζ/w  (%)');
title(['Curva de Resposta da Superfície Livre  ' ...
       sprintf('[f_1 = %.3f Hz]', f1_hz)]);
legend('Location', 'northwest'); grid on;
xlim([min(freq_num)*0.98, max(freq_num)*1.02]);
ylim([0, max([media_crista_pct_array; media_vale_pct_array])*1.15 + 1]);
saveas(f4, fullfile(output_folder, "amplitude_superficie_omega.png"));


% -------------------------------------------------------------------------
% F9: Diagrama de fase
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
grid on; ylim([-200 20]);
saveas(f9, fullfile(output_folder, "diagrama_fase_bode.png"));

% -------------------------------------------------------------------------
% F10: Curva de resposta do CM
%      Eixo Y: X_hat (%) = semi-amplitude do CM / largura do tanque
% -------------------------------------------------------------------------
f10 = figure('Visible', 'on');
plot(freq_num, amplitude_total_cm_pct_array, 'bo', 'LineWidth', 2, ...
    'MarkerFaceColor', 'b', 'MarkerSize', 6);
xlabel('Frequência adimensional  Ω = f / f_1');
ylabel('Amplitude  \hat{X}  (%)');
title(['Oscilação do CM — X_hat (%)  ' ...
       sprintf('[f_1 = %.3f Hz]', f1_hz)]);
grid on;
saveas(f10, fullfile(output_folder, "amplitude_cm_omega.png"));


% =========================================================================
% BLOCO 6 — SALVAMENTO FINAL DOS DADOS
% Colunas: [Omega, dado]
% =========================================================================
data_cm_pct            = [freq_num', amplitude_total_cm_pct_array];
data_media_deslocamento= [freq_num', media_deslocamento_cm_array];

% Alturas da onda em mm E em % para facilitar comparação
data_media_altura      = [freq_num', media_altura_mm_array, media_altura_pct_array];
data_media_maior_menor = [freq_num', media_maior_amp_mm_array, media_menor_amp_mm_array];
% Amplitudes da superfície em ζ/w (%)
%   col 3: cristas ζ_max/w*100  (positivo)
%   col 4: vales  |ζ_min|/w*100 (positivo)
%   col 5: altura total (crista+vale)/w*100
data_superficie_pct    = [freq_num', media_crista_pct_array, ...
                          media_vale_pct_array, media_altura_pct_array];
data_fase              = [freq_num', fase_graus_array];

save(fullfile(output_folder_dat, "dados_cm_total_percent.dat"),      'data_cm_pct',            '-ascii');
save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento', '-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"),     'data_media_maior_menor',  '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"),          'data_media_altura',       '-ascii');
save(fullfile(output_folder_dat, "dados_superficie_percent.dat"),    'data_superficie_pct',     '-ascii');
save(fullfile(output_folder_dat, "dados_fase.dat"),                  'data_fase',               '-ascii');

fprintf('\n=== Processamento completo. Dados em:\n  %s\n', output_folder_dat);

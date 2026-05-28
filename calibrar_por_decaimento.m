function [y_ref_local, ref_centro_global, px_to_mm] = calibrar_por_decaimento(params)
% CALIBRAR_POR_DECAIMENTO  Calibra y_ref_local e o centro de repouso do tanque
%   a partir de um vídeo de decaimento (motor ligado → parado → onda decai).
%
% O vídeo de decaimento é ideal porque:
%   1. Tem o motor rodando (garante que a câmera/tanque já está aquecido).
%   2. Após o motor parar e a onda decair completamente, o líquido
%      fica em repouso absoluto → frames perfeitos para calibração.
%
% USO:
%   params.video_path       — caminho completo do vídeo de decaimento
%   params.t_motor_para     — instante (s) em que o motor para
%   params.t_repouso        — instante (s) a partir do qual o líquido
%                             está em repouso (t_motor_para + tempo_decaimento)
%   params.n_frames_calib   — nº de frames estáticos usados (default: 10)
%   params.y_min, y_max     — ROI principal (px na imagem completa)
%   params.x_min, x_max     — ROI principal
%   params.y_dot_min/max    — ROI dos dots
%   params.x_dot_min/max    — ROI dos dots
%   params.y_max_busca      — limite vertical da busca da superfície (px na ROI)
%   params.y_min_busca      — limite vertical mínimo (abaixo dos dots)
%   params.dist_dots_mm     — distância entre dots em mm (NaN = usa fallback)
%   params.px_to_mm_fallback— px_to_mm legado (usado se dist_dots_mm=NaN)
%   params.offset_L_px      — offset da parede esquerda em relação ao centro
%                             do tanque (px, negativo). Opcional (default NaN
%                             → usa ROI inteira). Quando fornecido, a detecção
%                             é restrita ao interior do tanque, evitando
%                             colunas espúrias fora das paredes.
%   params.offset_R_px      — offset da parede direita (px, positivo). Idem.
%   params.margem_parede_px — margem (px) interna à parede para evitar menisco
%                             (default: 8). Só é usado se os offsets forem
%                             fornecidos.
%   params.MOSTRAR_CALIB    — true = mostra o frame calibrado (default: true)
%
% RETORNA:
%   y_ref_local     — linha da superfície livre em repouso (px na ROI)
%   ref_centro_global — posição global (px na imagem completa) do centro
%                       do tanque em repouso; usado para zerar o DC do
%                       deslocamento do tanque no loop principal
%   px_to_mm        — fator de escala calibrado (mm/px)
%
% INTEGRAÇÃO NO CÓDIGO PRINCIPAL (substitui o BLOCO 4.2 comentado):
%   params.video_path   = 'caminho\do\video_decaimento.mp4';
%   params.t_motor_para = 20;    % s
%   params.t_repouso    = 80;    % s (motor parou + ~60 s de decaimento)
%   params.y_min = y_min; params.y_max = y_max;
%   ... (demais campos)
%   [y_ref_local, ref_centro_global, px_to_mm] = calibrar_por_decaimento(params);

% =========================================================================
% Parâmetros com defaults
% =========================================================================
n_frames_calib   = obter_campo(params, 'n_frames_calib',    10);
MOSTRAR_CALIB    = obter_campo(params, 'MOSTRAR_CALIB',     true);
px_to_mm_fallback= obter_campo(params, 'px_to_mm_fallback', 0.431034482758620);
dist_dots_mm     = obter_campo(params, 'dist_dots_mm',      NaN);

y_min     = params.y_min;      y_max     = params.y_max;
x_min     = params.x_min;      x_max     = params.x_max;
y_dot_min = params.y_dot_min;  y_dot_max = params.y_dot_max;
x_dot_min = params.x_dot_min;  x_dot_max = params.x_dot_max;
y_max_busca = params.y_max_busca;
y_min_busca = obter_campo(params, 'y_min_busca', 5);

% Offsets das paredes do tanque (opcionais). Se fornecidos, a detecção da
% superfície fica restrita ao intervalo [col_L_calib, col_R_calib], igual
% ao loop principal. Isso elimina detecções espúrias fora do tanque
% (reflexos na borda da ROI, parede de vidro, etc.) e dá um y_ref mais
% preciso. Se NaN, a função usa toda a largura da ROI (comportamento antigo).
offset_L_px     = obter_campo(params, 'offset_L_px',     NaN);
offset_R_px     = obter_campo(params, 'offset_R_px',     NaN);
margem_parede_px= obter_campo(params, 'margem_parede_px', 8);

w_roi_calib = x_max - x_min + 1;

fprintf('\n=== CALIBRAÇÃO POR DECAIMENTO ===\n');
fprintf('  Vídeo: %s\n', params.video_path);

% =========================================================================
% Lê o vídeo e seleciona frames de repouso
% =========================================================================
vid = VideoReader(params.video_path);
fs  = vid.FrameRate;

frame_repouso_ini = min(round(params.t_repouso * fs) + 1, ...
                        floor(vid.Duration * fs) - n_frames_calib);
frame_repouso_ini = max(frame_repouso_ini, 1);

fprintf('  Usando frames %d a %d (t ≈ %.1f s em diante)\n', ...
    frame_repouso_ini, frame_repouso_ini + n_frames_calib - 1, params.t_repouso);

% =========================================================================
% PASSO 1: Calibração de px_to_mm via dots
% =========================================================================
fr_ref = read(vid, frame_repouso_ini);
gray_r = fr_ref(:,:,1);

roi_dots_r = gray_r(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
[cx_L_r, cx_R_r, ~] = detectar_dots(roi_dots_r);

px_to_mm = px_to_mm_fallback;
if ~isnan(dist_dots_mm) && ~isnan(cx_L_r) && ~isnan(cx_R_r)
    dist_px = abs(cx_R_r - cx_L_r);
    px_to_mm = dist_dots_mm / dist_px;
    fprintf('  px_to_mm calibrado: %.6f mm/px (dots a %.1f px)\n', px_to_mm, dist_px);
else
    fprintf('  px_to_mm (fallback): %.6f mm/px\n', px_to_mm);
end

% =========================================================================
% PASSO 2: Centro do tanque em repouso → ref_centro_global
% =========================================================================
centros = NaN(n_frames_calib, 1);
for ki = 1:n_frames_calib
    fr_i    = read(vid, frame_repouso_ini + ki - 1);
    gray_i  = fr_i(:,:,1);
    roi_d_i = gray_i(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
    [cxL, cxR, ~] = detectar_dots(roi_d_i);
    if ~isnan(cxL) && ~isnan(cxR)
        centros(ki) = (cxL + cxR) / 2 + x_dot_min - 1;   % pixel global
    end
end

ref_centro_global = median(centros, 'omitnan');
if isnan(ref_centro_global)
    ref_centro_global = (x_dot_min + x_dot_max) / 2;
    warning('calibrar_por_decaimento: dots não detectados — usando centro da ROI.');
end
fprintf('  Centro do tanque em repouso: %.1f px (global)\n', ref_centro_global);

% Range de colunas para a detecção (entre paredes, com margem de menisco).
% Idêntico ao cálculo do loop principal em V10_9_integ.m (BLOCO 4.4 PARTE 2).
mid_col_calib = round(ref_centro_global - x_min + 1);
if ~isnan(offset_L_px) && ~isnan(offset_R_px)
    col_L_calib = max(1,           round(mid_col_calib + offset_L_px + margem_parede_px));
    col_R_calib = min(w_roi_calib, round(mid_col_calib + offset_R_px - margem_parede_px));
    fprintf('  Paredes (calibração): cols %d a %d (mid=%d, offsets L=%+d R=%+d, margem=%d)\n', ...
        col_L_calib, col_R_calib, mid_col_calib, offset_L_px, offset_R_px, margem_parede_px);
else
    col_L_calib = 1;
    col_R_calib = w_roi_calib;
    fprintf('  Paredes (calibração): offsets não fornecidos — usando ROI inteira.\n');
end

% =========================================================================
% PASSO 3: y_ref_local — MESMO ALGORITMO DO LOOP PRINCIPAL (BLOCO 4.4 PARTE 2)
%
% Para garantir que o y_ref calibrado seja consistente em pixel com o que o
% loop principal vai detectar, replicamos aqui a mesma cadeia:
%
%   1) Janela de busca estreita: [ref_col - janela_busca, ref_col + janela_busca]
%      Como não temos `perfil_anterior` no primeiro frame, fazemos antes um
%      BOOTSTRAP por varredura ampla (toda a zona [y_min_busca, y_max_busca])
%      só para obter um ref inicial. A partir daí o algoritmo é idêntico ao
%      do loop principal.
%
%   2) Gradiente por coluna no canal V, igual ao loop principal:
%        V_win = double(V_roi(y1:y2, col));
%        dV    = gradient(movmean(V_win, 9));
%        zera n_borda px de cada extremidade
%        perfil(col) = y1 + argmin(dV) - 1
%
%   3) Pós-processamento idêntico (Estágios 1-3 do loop principal):
%        filloutliers('linear','movmedian',25)
%        fillmissing('pchip')
%        movmedian(21)
%
% Diferenças deliberadas em relação ao loop principal:
%   - Não há check temporal por jump_threshold (frames em repouso não saltam)
%   - Não há mascaramento por col_L_frame/col_R_frame (as paredes ainda não
%     foram calibradas neste ponto; o median sobre todas as colunas é robusto
%     a poucos outliers nas extremidades da ROI)
% =========================================================================

janela_busca = 75;   % deve casar com o do loop principal (BLOCO 4.4 PARTE 2)

% --- Bootstrap: varredura ampla no 1º frame para estimar ref_col inicial ---
fr_first      = read(vid, frame_repouso_ini);
roi_rgb_first = fr_first(y_min:y_max, x_min:x_max, :);
hsv_first     = rgb2hsv(double(roi_rgb_first) / 255);
V_first       = hsv_first(:,:,3);
V_zona_first  = V_first(y_min_busca:y_max_busca, :);

p_first = NaN(1, w_roi_calib);
for col = col_L_calib:col_R_calib
    V_col    = double(V_zona_first(:, col));
    V_smooth = movmean(V_col, 9);
    dV       = gradient(V_smooth);
    dV(1:5)         = 0;
    dV(end-4:end)   = 0;
    [gmin, idx_loc] = min(dV);
    if gmin < -0.001
        p_first(col) = y_min_busca + idx_loc - 1;
    end
end
p_first = fillmissing(filloutliers(p_first,'linear','movmedian',30),'pchip');
y_ref_bootstrap = round(median(p_first, 'omitnan'));
fprintf('  y_ref bootstrap (varredura ampla): %d px\n', y_ref_bootstrap);

% --- Detecção principal: idêntica ao loop principal ---
perfis_calib    = NaN(n_frames_calib, w_roi_calib);
perfil_anterior = NaN(1, w_roi_calib);

for ki = 1:n_frames_calib
    fr_i      = read(vid, frame_repouso_ini + ki - 1);
    roi_rgb_i = fr_i(y_min:y_max, x_min:x_max, :);
    hsv_i     = rgb2hsv(double(roi_rgb_i) / 255);
    V_i       = hsv_i(:,:,3);

    p_i = NaN(1, w_roi_calib);
    for col = col_L_calib:col_R_calib
        % ref_col: bootstrap no 1º frame; perfil_anterior depois (idem main)
        if ki == 1 || isnan(perfil_anterior(col))
            ref_col = y_ref_bootstrap;
        else
            ref_col = perfil_anterior(col);
        end

        y1 = max(5,           round(ref_col - janela_busca));
        y2 = min(y_max_busca, round(ref_col + janela_busca));
        if y2 <= y1, continue; end

        V_win    = double(V_i(y1:y2, col));
        V_smooth = movmean(V_win, 9);
        dV       = gradient(V_smooth);

        n_borda = min(5, floor(length(dV)/4));
        dV(1:n_borda)          = 0;
        dV(end-n_borda+1:end)  = 0;

        [grad_min, idx_local] = min(dV);
        if grad_min < -0.001
            p_i(col) = y1 + idx_local - 1;
        end
    end

    % Pós-processamento IDÊNTICO aos estágios 1-3 do loop principal
    p_i = filloutliers(p_i, 'linear', 'movmedian', 25);
    p_i = fillmissing(p_i, 'pchip');
    p_i = movmedian(p_i, 21);

    % Estágio 5 do loop principal: mascara colunas fora das paredes.
    % O fillmissing(pchip) extrapola para além das paredes; precisamos
    % apagar essa extrapolação para que o median final não seja contaminado
    % por colunas que não pertencem ao interior do tanque.
    p_i(1:col_L_calib-1)   = NaN;
    p_i(col_R_calib+1:end) = NaN;

    perfis_calib(ki, :) = p_i;
    perfil_anterior     = p_i;
end

perfil_medio = median(perfis_calib, 1, 'omitnan');
y_ref_local  = round(median(perfil_medio, 'omitnan'));

fprintf('  y_ref_local calibrado: %d px (na ROI) — algoritmo do loop principal\n', y_ref_local);

% =========================================================================
% PASSO 4: Visualização de confirmação
% =========================================================================
if MOSTRAR_CALIB
    fr_vis    = read(vid, frame_repouso_ini);
    roi_vis   = fr_vis(y_min:y_max, x_min:x_max, :);

    fig_c = figure('Name','Calibração — confirme y_ref e centro', ...
        'NumberTitle','off','Position',[100 100 900 600]);
    imshow(roi_vis); hold on;

    % Perfil médio detectado (azul)
    plot(1:w_roi_calib, perfil_medio, 'b-', 'LineWidth',1.5, ...
        'DisplayName','Perfil médio (calibração)');

    % y_ref final (laranja)
    yline(y_ref_local, 'Color',[1 0.5 0],'LineStyle','--','LineWidth',2, ...
        'DisplayName',sprintf('y\\_ref\\_local = %d px', y_ref_local));

    % Centro em repouso (verde)
    centro_roi = ref_centro_global - x_min + 1;
    xline(centro_roi,'g--','LineWidth',1.5, ...
        'DisplayName',sprintf('Centro repouso = %.0f px', ref_centro_global));

    % Paredes (ciano) — só desenha se os offsets foram fornecidos
    if ~isnan(offset_L_px) && ~isnan(offset_R_px)
        xline(col_L_calib,'Color',[0 0.7 0.9],'LineStyle','--','LineWidth',1.2, ...
            'DisplayName',sprintf('Parede L+margem = %d px', col_L_calib));
        xline(col_R_calib,'Color',[0 0.7 0.9],'LineStyle','--','LineWidth',1.2, ...
            'DisplayName',sprintf('Parede R-margem = %d px', col_R_calib));
    end

    title(sprintf(['Calibração OK  |  y\\_ref\\_local = %d px  |  ' ...
        'Centro global = %.0f px  |  px\\_to\\_mm = %.4f'], ...
        y_ref_local, ref_centro_global, px_to_mm), 'FontSize',10);
    legend('Location','northwest','FontSize',9);
    grid on;

    fprintf('  [Feche a figura para continuar]\n');
    waitfor(fig_c);
end

fprintf('=== Calibração concluída ===\n\n');
end

% =========================================================================
% Subfunções auxiliares (privadas ao arquivo)
% =========================================================================

function [cx_L, cx_R, cy_mid] = detectar_dots(roi_dots)
% Detecta os dois dots escuros na ROI e retorna os centróides X.
    [~, w_d] = size(roi_dots);
    hw = floor(w_d / 2);

    roi_L = roi_dots(:, 1:hw);
    roi_R = roi_dots(:, hw+1:end);

    cx_L   = NaN; cx_R = NaN; cy_mid = NaN;
    tol    = 60;

    % Dot esquerdo
    mn_L  = double(min(roi_L(:)));
    bin_L = imclearborder(bwareaopen(roi_L < (mn_L + tol), 10));
    pr_L  = regionprops(bin_L,'Centroid','Area','Eccentricity');
    vl_L  = find([pr_L.Area]>20 & [pr_L.Area]<600 & [pr_L.Eccentricity]<0.9);
    if ~isempty(vl_L)
        [~,iL] = max([pr_L(vl_L).Area]);
        cx_L   = pr_L(vl_L(iL)).Centroid(1);
        cy_mid = pr_L(vl_L(iL)).Centroid(2);
    end

    % Dot direito
    mn_R  = double(min(roi_R(:)));
    bin_R = imclearborder(bwareaopen(roi_R < (mn_R + tol), 10));
    pr_R  = regionprops(bin_R,'Centroid','Area','Eccentricity');
    vl_R  = find([pr_R.Area]>20 & [pr_R.Area]<600 & [pr_R.Eccentricity]<0.9);
    if ~isempty(vl_R)
        [~,iR] = max([pr_R(vl_R).Area]);
        cx_R   = pr_R(vl_R(iR)).Centroid(1) + hw;
    end
end

function val = obter_campo(s, campo, default)
% Retorna s.campo se existir, senão retorna default.
    if isfield(s, campo)
        val = s.(campo);
    else
        val = default;
    end
end

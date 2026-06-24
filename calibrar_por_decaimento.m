function [y_ref_local, ref_centro_global, px_to_mm, ref_cx_L_rest, ref_cx_R_rest, ...
          ref_cy_L_rest, ref_cy_R_rest, template_L, template_R] = calibrar_por_decaimento(params)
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
%   params.modo_filtro      — 'V_drop' (default, setup âmbar) ou 'S_rise'
%                             (setup branco com água púrpura). Determina o
%                             canal HSV (V ou S) e o sentido do gradiente
%                             (min/max) usados na detecção. DEVE casar com
%                             o MODO_FILTRO do loop principal.
%   params.janela_busca     — semi-largura da janela vertical da detecção
%                             principal (default: 150). DEVE casar com a do
%                             loop principal para o y_ref bater em pixel.
%   params.MOSTRAR_CALIB    — true = mostra o frame calibrado (default: true)
%
% RETORNA:
%   y_ref_local       — linha da superfície livre em repouso (px na ROI)
%   ref_centro_global — posição global (px na imagem completa) do centro
%                       do tanque em repouso; usado para zerar o DC do
%                       deslocamento do tanque no loop principal
%   px_to_mm          — fator de escala calibrado (mm/px)
%   ref_cx_L_rest     — posição x do dot ESQUERDO em repouso (coord roi_dots).
%                       Usado como seed inicial para last_cx_L no loop
%                       principal, evitando que o primeiro frame caia em
%                       fallback "maior blob" e selecione um reflexo.
%   ref_cx_R_rest     — idem dot direito.
%   ref_cy_L_rest     — posição y do dot esquerdo em repouso (coord roi_dots).
%   ref_cy_R_rest     — idem dot direito.
%   template_L        — patch 2D (uint8) do dot esquerdo em repouso, usado
%                       para tracking por normxcorr2 no loop principal.
%                       Tamanho fixo TPL_SIZE×TPL_SIZE (default 25).
%   template_R        — idem dot direito.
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
modo_filtro      = obter_campo(params, 'modo_filtro',       'V_drop');
janela_busca     = obter_campo(params, 'janela_busca',      150);

% Templates dos dots (opcionais) — vindos da calibração interativa de paredes.
% Se fornecidos, usa template matching para encontrar dots no vídeo de
% decaimento (muito mais robusto que morfológico em setups de baixo contraste).
% Se vazios, faz fallback para detectar_dots morfológico.
tpl_L_in     = obter_campo(params, 'template_L',     []);
tpl_R_in     = obter_campo(params, 'template_R',     []);
seed_cx_L_in = obter_campo(params, 'ref_cx_L_seed',  NaN);
seed_cx_R_in = obter_campo(params, 'ref_cx_R_seed',  NaN);
seed_cy_L_in = obter_campo(params, 'ref_cy_L_seed',  NaN);
seed_cy_R_in = obter_campo(params, 'ref_cy_R_seed',  NaN);
usar_template_calib = ~isempty(tpl_L_in) && ~isempty(tpl_R_in);

% Realce do dot (mesmo flag do V12) — aplicado em TODA extração de roi_dots
% aqui, p/ manter consistência com o template e com a busca do loop principal.
usar_realce = obter_campo(params, 'usar_realce_dot',   false);
metodo_realce = obter_campo(params, 'metodo_realce_dot', 'tophat');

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
% Usa detectar_dots.m com threshold percentil (mais robusto ao contraste).
% =========================================================================
fr_ref = read(vid, frame_repouso_ini);
gray_r = fr_ref(:,:,1);

roi_dots_r = realce_dot(fr_ref(y_dot_min:y_dot_max, x_dot_min:x_dot_max, :), usar_realce, metodo_realce);

opts_dots_cal.threshold_metodo = 'percentil';
opts_dots_cal.threshold_pct    = 1;
[cx_L_r, cx_R_r, ~, ~, ok_L_r, ok_R_r] = detectar_dots(roi_dots_r, opts_dots_cal);

px_to_mm = px_to_mm_fallback;
if ~isnan(dist_dots_mm) && ok_L_r && ok_R_r
    dist_px = abs(cx_R_r - cx_L_r);
    px_to_mm = dist_dots_mm / dist_px;
    fprintf('  px_to_mm calibrado: %.6f mm/px (dots a %.1f px)\n', px_to_mm, dist_px);
else
    fprintf('  px_to_mm (fallback): %.6f mm/px\n', px_to_mm);
end

% =========================================================================
% PASSO 2: Centro do tanque em repouso → ref_centro_global
% Propaga prior espacial entre frames sucessivos do decaimento — mesma
% lógica do tracking principal, para máxima estabilidade.
% Também acumula as posições individuais (cx_L, cx_R) por frame para que a
% calibração retorne a posição mediana dos dots em repouso, usada como
% SEED inicial de last_cx_L/R no loop principal do COD_IRPHE_V12.
% =========================================================================
centros   = NaN(n_frames_calib, 1);
cxL_hist  = NaN(n_frames_calib, 1);
cxR_hist  = NaN(n_frames_calib, 1);
cyL_hist  = NaN(n_frames_calib, 1);
cyR_hist  = NaN(n_frames_calib, 1);

if usar_template_calib
    fprintf('  Usando template matching para detectar dots (templates da calibração de paredes)\n');
    last_cxL = seed_cx_L_in;  last_cyL = seed_cy_L_in;
    last_cxR = seed_cx_R_in;  last_cyR = seed_cy_R_in;
else
    fprintf('  Usando detectar_dots morfológico (sem templates pré-calibrados)\n');
    last_cxL = NaN;  last_cyL = NaN;
    last_cxR = NaN;  last_cyR = NaN;
end

for ki = 1:n_frames_calib
    fr_i    = read(vid, frame_repouso_ini + ki - 1);
    gray_i  = fr_i(:,:,1);
    roi_d_i = realce_dot(fr_i(y_dot_min:y_dot_max, x_dot_min:x_dot_max, :), usar_realce, metodo_realce);

    if usar_template_calib
        opts_tpl.last_cx_L = last_cxL;  opts_tpl.last_cy_L = last_cyL;
        opts_tpl.last_cx_R = last_cxR;  opts_tpl.last_cy_R = last_cyR;
        opts_tpl.search_radius_x = 30;  opts_tpl.search_radius_y = 15;
        opts_tpl.score_min       = 0.3;
        [cxL, cxR, cyL, cyR, okL, okR, ~, ~] = ...
            detectar_dots_template(roi_d_i, tpl_L_in, tpl_R_in, opts_tpl);
    else
        opts_dots_cal.last_cx_L = last_cxL;
        opts_dots_cal.last_cx_R = last_cxR;
        [cxL, cxR, cyL, cyR, okL, okR] = detectar_dots(roi_d_i, opts_dots_cal);
    end

    if okL, last_cxL = cxL; last_cyL = cyL; cxL_hist(ki) = cxL; cyL_hist(ki) = cyL; end
    if okR, last_cxR = cxR; last_cyR = cyR; cxR_hist(ki) = cxR; cyR_hist(ki) = cyR; end

    if okL && okR
        centros(ki) = (cxL + cxR) / 2 + x_dot_min - 1;   % pixel global
    end
end

% =========================================================================
% Pós-loop: calcula posições medianas dos dots e o centro do tanque.
% Aplica fallback para os seeds da calibração de paredes quando a detecção
% no decaimento falha (ex.: setup de baixo contraste onde o morfológico
% não consegue, mas o usuário já clicou nos dots).
% =========================================================================

% Medianas das posições dos dots ao longo do decaimento
ref_cx_L_rest = median(cxL_hist, 'omitnan');
ref_cx_R_rest = median(cxR_hist, 'omitnan');
ref_cy_L_rest = median(cyL_hist, 'omitnan');
ref_cy_R_rest = median(cyR_hist, 'omitnan');

% Fallback para seeds quando a mediana é NaN (todas detecções falharam)
if isnan(ref_cx_L_rest) && ~isnan(seed_cx_L_in)
    ref_cx_L_rest = seed_cx_L_in;
    ref_cy_L_rest = seed_cy_L_in;
    fprintf('  Dot L em repouso: usando seed da calibração de paredes\n');
end
if isnan(ref_cx_R_rest) && ~isnan(seed_cx_R_in)
    ref_cx_R_rest = seed_cx_R_in;
    ref_cy_R_rest = seed_cy_R_in;
    fprintf('  Dot R em repouso: usando seed da calibração de paredes\n');
end

if ~isnan(ref_cx_L_rest) && ~isnan(ref_cx_R_rest)
    fprintf('  Dots em repouso (roi_dots coords): L=(%.1f, %.1f) | R=(%.1f, %.1f)\n', ...
        ref_cx_L_rest, ref_cy_L_rest, ref_cx_R_rest, ref_cy_R_rest);
end

% Centro do tanque (em coords globais): mediana das detecções OK; senão,
% calcula via posições individuais dos dots; senão, fallback do meio da ROI.
ref_centro_global = median(centros, 'omitnan');
if isnan(ref_centro_global)
    if ~isnan(ref_cx_L_rest) && ~isnan(ref_cx_R_rest)
        ref_centro_global = (ref_cx_L_rest + ref_cx_R_rest)/2 + x_dot_min - 1;
        fprintf('  ref_centro_global via seeds dos dots: %.1f px (global)\n', ref_centro_global);
    else
        ref_centro_global = (x_dot_min + x_dot_max) / 2;
        warning('calibrar_por_decaimento: dots não detectados e sem seeds — usando centro da ROI.');
    end
end
fprintf('  Centro do tanque em repouso: %.1f px (global)\n', ref_centro_global);

% =========================================================================
% TEMPLATES para tracking por normxcorr2 no loop principal.
%
% Preferência:
%   1) Reusa templates da calibração interativa de paredes (mais consistente
%      com os vídeos de experimento que serão usados no loop principal —
%      mesma iluminação, mesmo nível de motion blur).
%   2) Senão, extrai templates do frame_repouso_ini do vídeo de decaimento
%      ao redor das posições medianas detectadas em PASSO 2.
% =========================================================================
TPL_HALF = 12;
template_L = [];
template_R = [];

if ~isempty(tpl_L_in) && ~isempty(tpl_R_in)
    template_L = tpl_L_in;
    template_R = tpl_R_in;
    fprintf('  Templates: reusados da calibração interativa de paredes (%dx%d px)\n', ...
        size(template_L,1), size(template_L,2));
else
    fr_tpl    = read(vid, frame_repouso_ini);
    gray_tpl  = fr_tpl(:,:,1);
    roi_d_tpl = realce_dot(fr_tpl(y_dot_min:y_dot_max, x_dot_min:x_dot_max, :), usar_realce, metodo_realce);

    template_L = extrair_template_dot(roi_d_tpl, ref_cx_L_rest, ref_cy_L_rest, TPL_HALF, 'L');
    template_R = extrair_template_dot(roi_d_tpl, ref_cx_R_rest, ref_cy_R_rest, TPL_HALF, 'R');
    if ~isempty(template_L) && ~isempty(template_R)
        fprintf('  Templates extraídos do decaimento: L=%dx%d R=%dx%d px\n', ...
            size(template_L,1), size(template_L,2), size(template_R,1), size(template_R,2));
    else
        warning(['Templates dos dots incompletos (L vazio=%d, R vazio=%d) — ' ...
                 'NCC desabilitado nesse lado. Suba y_dot_min e recalibre.'], ...
                 isempty(template_L), isempty(template_R));
    end
end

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

fprintf('  Modo do filtro: %s | janela_busca = %d\n', modo_filtro, janela_busca);

% --- Bootstrap: varredura AMPLA no 1º frame ---
% Para o bootstrap, chamamos detectar_superficie() com:
%   - ref_col (y_ref_local do params) = midpoint do range de busca
%   - janela_busca = metade do range de busca
% Resultado: a janela [y1, y2] cobre exatamente [y_min_busca, y_max_busca],
% varrendo TODA a zona de busca para encontrar a superfície sem prior.
fr_first      = read(vid, frame_repouso_ini);
roi_rgb_first = fr_first(y_min:y_max, x_min:x_max, :);

ref_meio       = round((y_min_busca + y_max_busca) / 2);
janela_amplo   = ceil((y_max_busca - y_min_busca) / 2);

det_bootstrap.modo_filtro     = modo_filtro;
det_bootstrap.col_L           = col_L_calib;
det_bootstrap.col_R           = col_R_calib;
det_bootstrap.w_roi           = w_roi_calib;
det_bootstrap.perfil_anterior = NaN(1, w_roi_calib);
det_bootstrap.y_ref_local     = ref_meio;
det_bootstrap.y_max_busca     = y_max_busca;
det_bootstrap.janela_busca    = janela_amplo;

p_first = detectar_superficie(roi_rgb_first, det_bootstrap);
p_first = fillmissing(filloutliers(p_first,'linear','movmedian',30),'pchip');
y_ref_bootstrap = round(median(p_first, 'omitnan'));
fprintf('  y_ref bootstrap (varredura ampla): %d px\n', y_ref_bootstrap);

% --- Detecção principal: idêntica ao loop principal ---
% A partir daqui usamos a janela ESTREITA (janela_busca do params), com
% ref_col vindo de perfil_anterior(col) — exatamente o mesmo método do
% BLOCO 4.4 PARTE 2 do COD_IRPHE_V12.m.
perfis_calib    = NaN(n_frames_calib, w_roi_calib);
perfil_anterior = NaN(1, w_roi_calib);

for ki = 1:n_frames_calib
    fr_i      = read(vid, frame_repouso_ini + ki - 1);
    roi_rgb_i = fr_i(y_min:y_max, x_min:x_max, :);

    det_main.modo_filtro     = modo_filtro;
    det_main.col_L           = col_L_calib;
    det_main.col_R           = col_R_calib;
    det_main.w_roi           = w_roi_calib;
    det_main.perfil_anterior = perfil_anterior;
    det_main.y_ref_local     = y_ref_bootstrap;
    det_main.y_max_busca     = y_max_busca;
    det_main.janela_busca    = janela_busca;

    p_i = detectar_superficie(roi_rgb_i, det_main);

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

function val = obter_campo(s, campo, default)
% Retorna s.campo se existir, senão retorna default.
    if isfield(s, campo)
        val = s.(campo);
    else
        val = default;
    end
end

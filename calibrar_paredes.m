function [offset_L_px, offset_R_px, mid_col_calib, ...
          ref_cx_L, ref_cx_R, ref_cy_L, ref_cy_R, ...
          template_L, template_R] = calibrar_paredes(video_path, p)
% CALIBRAR_PAREDES  Calibração interativa COMPLETA: paredes + dots + templates.
%
% Em vez de tentar detectar os dots automaticamente (frágil em setups de
% baixo contraste), pede 4 cliques ao usuário:
%
%   1) Parede ESQUERDA  (borda interna)
%   2) Parede DIREITA   (borda interna)
%   3) Dot ESQUERDO     (centro)
%   4) Dot DIREITO      (centro)
%
% A partir disso extrai:
%   - offset_L_px, offset_R_px  : distância do centro até cada parede
%   - mid_col_calib             : centro do tanque (média dos dois dots clicados)
%   - ref_cx_L, ref_cy_L        : coord do dot esquerdo (em sistema da roi_dots)
%   - ref_cx_R, ref_cy_R        : coord do dot direito
%   - template_L, template_R    : patches 25x25 ao redor de cada dot,
%                                 usados pelo tracking via normxcorr2 no V12
%
% Templates extraídos do mesmo vídeo onde o usuário fez os cliques —
% melhor casamento de iluminação com os vídeos de experimento.
%
% Entradas:
%   video_path : caminho do vídeo usado para calibração
%   p          : struct com .y_min .y_max .x_min .x_max .y_dot_min .y_dot_max
%                .x_dot_min .x_dot_max

    fprintf('\n>>> CALIBRAÇÃO INTERATIVA: PAREDES + DOTS + TEMPLATES <<<\n');

    vid_cal = VideoReader(video_path);
    fr_cal  = read(vid_cal, 5);   % frame 5: tanque ainda em repouso

    % ROI da imagem (onde o usuário clica) e ROI dos dots (de onde os
    % templates são extraídos)
    roi_rgb_cal = fr_cal(p.y_min:p.y_max, p.x_min:p.x_max, :);
    gray_full   = fr_cal(:,:,1);
    % roi_d_cal com o MESMO realce usado na busca por frame (flag do V12).
    if isfield(p,'usar_realce_dot'), p_usar = p.usar_realce_dot; else, p_usar = false; end
    if isfield(p,'metodo_realce_dot'), p_met = p.metodo_realce_dot; else, p_met = 'tophat'; end
    roi_d_cal   = realce_dot(fr_cal(p.y_dot_min:p.y_dot_max, p.x_dot_min:p.x_dot_max, :), p_usar, p_met);

    % Offset y entre a ROI principal e a ROI dos dots (para converter cliques)
    y_offset_roi_to_dots = p.y_dot_min - p.y_min;

    % Exibe e pede 4 cliques
    fig_c = figure('Name', ...
        'Calibração: 4 cliques — parede ESQ, parede DIR, dot ESQ, dot DIR', ...
        'NumberTitle','off','MenuBar','none');
    imshow(roi_rgb_cal); hold on;
    title({'\bfClique nesta ordem (4 cliques):\rm'; ...
           '1) Parede ESQUERDA — borda interna'; ...
           '2) Parede DIREITA — borda interna'; ...
           '3) Dot ESQUERDO — centro'; ...
           '4) Dot DIREITO — centro'}, 'FontSize', 10);

    fprintf('  Aguardando 4 cliques na figura...\n');
    [x_clicks, y_clicks] = ginput(4);
    close(fig_c);

    if length(x_clicks) < 4
        error('calibrar_paredes: foram esperados 4 cliques, mas só %d foram dados.', length(x_clicks));
    end

    % --- Separa cliques (paredes 1-2, dots 3-4) ---
    x_walls = sort(x_clicks(1:2));   % garante ordem esq < dir

    x_dots_raw = x_clicks(3:4);
    y_dots_raw = y_clicks(3:4);
    [x_dots, sort_idx] = sort(x_dots_raw);
    y_dots = y_dots_raw(sort_idx);

    cx_L_roi = x_dots(1);   cy_L_roi = y_dots(1);
    cx_R_roi = x_dots(2);   cy_R_roi = y_dots(2);

    % --- Centro do tanque: média entre os dois dots ---
    mid_col_calib = round((cx_L_roi + cx_R_roi) / 2);
    fprintf('  Centro do tanque (média dos dots): col %d (px na ROI)\n', mid_col_calib);

    % --- Offsets das paredes ---
    offset_L_px = round(x_walls(1) - mid_col_calib);
    offset_R_px = round(x_walls(2) - mid_col_calib);
    fprintf('  Offsets calibrados: L=%+d px | R=%+d px\n', offset_L_px, offset_R_px);

    % --- Conversão de coords ROI → roi_dots (x igual quando x_dot_min == x_min) ---
    % (em V12 isso é verdade; se diferir, ajustar aqui)
    ref_cx_L = cx_L_roi;
    ref_cx_R = cx_R_roi;
    ref_cy_L = cy_L_roi - y_offset_roi_to_dots;
    ref_cy_R = cy_R_roi - y_offset_roi_to_dots;
    fprintf('  Dots (em coords roi_dots): L=(%.1f, %.1f) | R=(%.1f, %.1f)\n', ...
        ref_cx_L, ref_cy_L, ref_cx_R, ref_cy_R);

    % --- Extrai templates ao redor de cada dot (robusto a borda) ---
    TPL_HALF = 12;
    template_L = extrair_template_dot(roi_d_cal, ref_cx_L, ref_cy_L, TPL_HALF, 'L');
    template_R = extrair_template_dot(roi_d_cal, ref_cx_R, ref_cy_R, TPL_HALF, 'R');

    if ~isempty(template_L) && ~isempty(template_R)
        fprintf('  Templates extraídos: L=%dx%d R=%dx%d px (centro nos dots clicados)\n', ...
            size(template_L,1), size(template_L,2), size(template_R,1), size(template_R,2));
    else
        warning(['Templates incompletos (L vazio=%d, R vazio=%d). O dot ' ...
                 'correspondente ficou perto da borda da roi_dots — suba ' ...
                 'y_dot_min e recalibre.'], isempty(template_L), isempty(template_R));
    end
end

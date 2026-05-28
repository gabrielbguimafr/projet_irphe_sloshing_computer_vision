function [offset_L_px, offset_R_px, mid_col_calib] = calibrar_paredes(video_path, p)
% CALIBRAR_PAREDES  Calibração interativa dos offsets das paredes do tanque.
%
% Abre um frame representativo (tanque em repouso), detecta o centro do
% tanque pelos dots e pede ao usuário 2 cliques nas bordas internas das
% paredes (esquerda e direita). Retorna os offsets em px (do centro até
% cada parede), constantes no referencial do tanque.
%
% Entradas:
%   video_path : caminho do vídeo usado para calibração (string/char)
%   p          : struct com os campos de ROI necessários:
%                  .y_min .y_max .x_min .x_max
%                  .y_dot_min .y_dot_max .x_dot_min .x_dot_max
%
% Saídas:
%   offset_L_px   : offset da parede esquerda (px, negativo)
%   offset_R_px   : offset da parede direita  (px, positivo)
%   mid_col_calib : coluna do centro do tanque na ROI no frame de calibração
%
% Extraído do BLOCO 3.5 do COD_IRPHE (fatoração V12).

    fprintf('\n>>> CALIBRAÇÃO DAS PAREDES (offsets) <<<\n');

    % Lê o vídeo e um frame representativo com o tanque estático
    vid_cal = VideoReader(video_path);
    fr_cal  = read(vid_cal, 5);   % frame 5: tanque ainda em repouso

    % Detecta o centro dos dots nesse frame (mesmo algoritmo da PARTE 1)
    gray_cal_full = fr_cal(:,:,1);
    roi_d_cal = gray_cal_full(p.y_dot_min:p.y_dot_max, p.x_dot_min:p.x_dot_max);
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
        mid_global_calib = (cx_L_c + cx_R_c)/2 + p.x_dot_min - 1;
    else
        mid_global_calib = (p.x_dot_min + p.x_dot_max) / 2;
        warning('Dots não detectados no frame de calibração — usando centro da ROI.');
    end
    mid_col_calib = round(mid_global_calib - p.x_min + 1);
    fprintf('  Centro do tanque no frame de calibração: col %d (px na ROI)\n', mid_col_calib);

    % Exibe o frame da ROI e pede 2 cliques nas paredes internas
    roi_rgb_cal = fr_cal(p.y_min:p.y_max, p.x_min:p.x_max, :);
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
end

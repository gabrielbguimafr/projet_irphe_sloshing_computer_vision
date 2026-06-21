% =========================================================================
% OBTER_ROI_COMPLETO.m
% Calibração interativa de todos os parâmetros geométricos do experimento.
%
% O que este script faz:
%   1. Mostra o frame completo → desenhe o retângulo da ROI PRINCIPAL
%      (área onde a superfície livre é detectada).
%   2. Mostra o frame completo → desenhe o retângulo da ROI DOS DOTS
%      (área menor onde os pontos de rastreamento do tanque estão).
%   3. Mostra o frame RECORTADO da ROI principal → clique numa linha
%      horizontal para definir y_ref_local (posição da superfície livre
%      em repouso, em coordenadas da ROI, não da imagem completa).
%   4. Imprime todos os parâmetros prontos para copiar no código principal.
%
% ATENÇÃO: y_ref_local é contado a partir do TOPO da ROI principal (linha 1
% = topo da ROI, não topo da imagem completa). Por isso é necessário mostrar
% o frame já recortado antes de clicar.
% =========================================================================

clear; close all;

% --- Arquivo de vídeo (altere o caminho) ---
caminho_video = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\0900\064_0900_1055d.mp4';


% =========================================================================
% PASSO 1 — ROI PRINCIPAL (superfície livre)
% =========================================================================
video = VideoReader(caminho_video);
% Número do frame a usar como referência (frame estático, tanque em repouso)
n_frame_ref = video.NumFrames;
frame = read(video, n_frame_ref);

fig1 = figure('Name', 'PASSO 1 — Desenhe a ROI PRINCIPAL', ...
    'NumberTitle','off', 'Position',[50 100 900 700]);
imshow(frame);
title({'PASSO 1: ROI PRINCIPAL (detecção da superfície livre)'; ...
    'Desenhe o retângulo e clique duas vezes para confirmar'}, ...
    'FontSize', 11, 'Color','red');

% h_roi = drawrectangle('Color','red','LineWidth',2);
% input('  [ENTER para confirmar a ROI principal]');

% pos = round(h_roi.Position);   % [x, y, largura, altura]
% x_min = pos(1);
% y_min = pos(2);
% x_max = x_min + pos(3) - 1;
% y_max = y_min + pos(4) - 1;
y_min = 1823;
y_max = 2583;
x_min = 273;  x_max = 1539;

w_roi = x_max - x_min + 1;
h_roi_px = y_max - y_min + 1;

fprintf('\n--- ROI principal definida ---\n');
fprintf('  x_min=%d  x_max=%d  y_min=%d  y_max=%d\n', x_min,x_max,y_min,y_max);
fprintf('  Largura=%d px  |  Altura=%d px\n', w_roi, h_roi_px);
close(fig1);

% =========================================================================
% PASSO 2 — ROI DOS DOTS (pontos de rastreamento do tanque)
% =========================================================================
fig2 = figure('Name', 'PASSO 2 — Desenhe a ROI DOS DOTS', ...
    'NumberTitle','off', 'Position',[50 100 900 700]);
imshow(frame);
% Mostra a ROI principal como referência visual
rectangle('Position',[x_min, y_min, w_roi, h_roi_px], ...
    'EdgeColor','red','LineWidth',2,'LineStyle','--');
title({'PASSO 2: ROI DOS DOTS (pontos de rastreamento do tanque)'; ...
    'Desenhe o retângulo sobre os dois pontos marcados no tanque'; ...
    '(linha vermelha tracejada = ROI principal para referência)'}, ...
    'FontSize', 11, 'Color','blue');

h_dots = drawrectangle('Color','blue','LineWidth',2);
input('  [ENTER para confirmar a ROI dos dots]');

pos_d = round(h_dots.Position);
x_dot_min = pos_d(1);
y_dot_min = pos_d(2);
x_dot_max = x_dot_min + pos_d(3) - 1;
y_dot_max = y_dot_min + pos_d(4) - 1;

fprintf('\n--- ROI dos dots definida ---\n');
fprintf('  x_dot_min=%d  x_dot_max=%d  y_dot_min=%d  y_dot_max=%d\n', ...
    x_dot_min, x_dot_max, y_dot_min, y_dot_max);
close(fig2);

% =========================================================================
% PASSO 3 — y_ref_local: posição da superfície livre na ROI recortada
%
% Mostra o frame RECORTADO (só a ROI principal). Clique na linha da
% superfície livre em repouso. O y retornado é contado a partir do topo
% da ROI (pixel 1 = primeira linha da ROI), que é exatamente o que o
% código principal usa como y_ref_local.
% =========================================================================



frame_roi = frame(y_min:y_max, x_min:x_max, :);

fig3 = figure('Name', 'PASSO 3 — Clique na superfície livre (y_ref_local)', ...
    'NumberTitle','off', 'Position',[50 100 900 700]);
imshow(frame_roi);
title({'PASSO 3: CLIQUE na posição da superfície livre em REPOUSO'; ...
    'As coordenadas exibidas são relativas à ROI recortada'; ...
    '(pixel y=1 = topo da ROI, que é y_min da imagem completa)'}, ...
    'FontSize', 11, 'Color',[0.6 0.3 0]);

% Mostra régua lateral para orientação
hold on;
for yy = 50:50:h_roi_px
    line([1, 15], [yy, yy], 'Color','yellow','LineWidth',1);
    text(17, yy, sprintf('%d',yy), 'Color','yellow','FontSize',7);
end

fprintf('\n  Clique na posição da superfície em repouso no frame recortado...\n');
[~, y_click_roi] = ginput(1);
y_ref_local = round(y_click_roi);
y_ref_local = max(1, min(h_roi_px, y_ref_local));

% Desenha a linha de referência clicada
line([1, w_roi], [y_ref_local, y_ref_local], ...
    'Color','white','LineWidth',2,'LineStyle','--');
text(10, y_ref_local - 8, sprintf('y\\_ref\\_local = %d px', y_ref_local), ...
    'Color','white','FontSize',11,'FontWeight','bold');

% Verificação: posição global correspondente
y_ref_global = y_min + y_ref_local - 1;
fprintf('  y_ref_local (na ROI)     = %d px\n', y_ref_local);
fprintf('  Equivalente global       = %d px (y_min+y_ref_local-1)\n', y_ref_global);

input('  [ENTER para fechar e ver o resumo final]');
close(fig3);

% =========================================================================
% RESUMO FINAL — parâmetros prontos para colar no código principal
% =========================================================================
fprintf('\n');
fprintf('=================================================================\n');
fprintf('  PARÂMETROS — copie e cole no código principal (BLOCO 1)\n');
fprintf('=================================================================\n');
fprintf('\n  %% --- ROI principal (detecção da superfície livre) ---\n');
fprintf('  x_min = %d;\n', x_min);
fprintf('  x_max = %d;\n', x_max);
fprintf('  y_min = %d;\n', y_min);
fprintf('  y_max = %d;\n', y_max);
fprintf('\n  %% --- ROI dos dots (rastreamento do tanque) ---\n');
fprintf('  x_dot_min = %d;\n', x_dot_min);
fprintf('  x_dot_max = %d;\n', x_dot_max);
fprintf('  y_dot_min = %d;\n', y_dot_min);
fprintf('  y_dot_max = %d;\n', y_dot_max);
fprintf('\n  %% --- Referência da superfície livre em repouso ---\n');
fprintf('  y_ref_override = %d;   %% px na ROI | equivale ao pixel global %d\n', ...
    y_ref_local, y_ref_global);
fprintf('\n  %% --- Dimensões calculadas ---\n');
fprintf('  w_roi    = %d px  (x_max - x_min + 1)\n', w_roi);
fprintf('  h_roi    = %d px  (y_max - y_min + 1)\n', h_roi_px);
fprintf('=================================================================\n\n');

% Salva os parâmetros num arquivo .mat para uso posterior
arquivo_saida = fullfile(fileparts(caminho_video), 'parametros_roi.mat');
save(arquivo_saida, 'x_min','x_max','y_min','y_max', ...
    'x_dot_min','x_dot_max','y_dot_min','y_dot_max', 'y_ref_local');
fprintf('Parâmetros salvos em: %s\n', arquivo_saida);
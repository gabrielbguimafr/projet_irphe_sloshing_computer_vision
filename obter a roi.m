clear all
% Ler o primeiro frame do vídeo
video = VideoReader('C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\faraday.mp4');
frame = read(video, 1);

% Mostrar o frame
imshow(frame);
title('Selecione a caixa (ROI) com o mouse');

% Desenhar a ROI manualmente
h = drawrectangle('Color', 'red');

% Obter as coordenadas da caixa
roi_pos = round(h.Position);  % [x, y, largura, altura]
x_min = roi_pos(1);
y_min = roi_pos(2);
x_max = x_min + roi_pos(3) - 1;
y_max = y_min + roi_pos(4) - 1;

fprintf('x_min = %d, x_max = %d, y_min = %d, y_max = %d\n', ...
        x_min, x_max, y_min, y_max);
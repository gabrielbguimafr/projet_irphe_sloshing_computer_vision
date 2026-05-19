clear all; close all;

% ROI fixa
y_min = 485; y_max = 1016;
x_min = 165;  x_max = 974;
% y_min = 300; y_max = 1920;
w_roi = x_max - x_min + 1;
h_roi = y_max - y_min + 1;

% Linha de referência (horizontal) no meio da ROI
y_ref_local = 541+175+4.3660; %533 + 175; %741px teoricamente, mas o vídeo não pega o tanque desde a base
y_ref_global = 1031;%y_min + y_ref_local - 1;

search_window = 400;  % Valor de procura para perfil A SEARCH_WINDOW DEVE SER ALTA PARA CASOS DE GRANDE RESSONÂNCIA
y_search_min = max(1, y_ref_local - search_window);
y_search_max = min(h_roi, y_ref_local + search_window);

freq = {'400'}%,'100', '150', '200', '250', '275', '290', '300', '310', '325', '350', '400', '450', '500'};
output_folder = 'C:\Users\gabri\Desktop\Sloshing\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\';
% Mean value of crest and troughts
media_maior_amp_mm_array = zeros(length(freq),1);
media_menor_amp_mm_array = zeros(length(freq),1);
media_altura_mm_array = zeros(length(freq),1);
% Média do deslocamento do CM
media_deslocamento_cm_array = zeros(length(freq), 1);

for j= 1:length(freq)
% Carrega vídeo
nom_video = ["C:\Users\gabri\Desktop\Sloshing\20260129_152057.mp4"];
video = VideoReader(nom_video);
nFrames = floor((video.Duration * video.FrameRate));

% Inicializa matrizes para armazenar as alturas com sinal
surface_profiles = NaN(nFrames, w_roi);

% Separação entre esquerda e direita
mid_col = round(w_roi / 2);
left_profiles = NaN(nFrames, mid_col);
right_profiles = NaN(nFrames, w_roi - mid_col);

%Array amplitude no tempo
amp_left_time = NaN(nFrames, 1);
amp_right_time = NaN(nFrames, 1);

amp_signed_left_time = NaN(nFrames, 1);
amp_signed_right_time = NaN(nFrames, 1);

%Calculo do centro de massa
area_direita = NaN(nFrames, 1);
area_esquerda = NaN(nFrames, 1);
deslocamento_cm = NaN(nFrames, 1);  % deslocamento do centro de massa em mm


% Conversão de pixels para milímetros
px_to_mm = 0.101010%0.084455945;  % dividido da tabela do excel

jump_threshold_temporal = 90; %700;  % valor aonde será excluído o frame se ultrapassar
perfil_anterior = NaN(1, w_roi);  % Array que armazena o perfil anterior para comparar com o atual(sistema de filtro)

maior_amp_por_frame = NaN(nFrames, 1);
menor_amp_por_frame = NaN(nFrames, 1);

for k = 1:nFrames
    frame = read(video, k);  % Lê o frame original RGB

    % 1. Saturação
    hsv_frame = rgb2hsv(frame);
    S = hsv_frame(:, :, 2);
    saturation_mask = S < 0.25;
    
    % 2. Correções de imagem
    frame_dark = imadjust(frame, [], [], 0.25);
    frame_contrast = imadjust(frame_dark, stretchlim(frame_dark, [0.90 0.99]), []);
    
    % 3. Cinza
    gray = rgb2gray(frame_contrast);
    
    % 4. Brilho
    brightness_mask = gray > 80;
    
    % 5. Máscara combinada
    combined_mask = saturation_mask | brightness_mask;
    gray(combined_mask) = 255;
    
    % 6. Suavização
    gray_filtered = imgaussfilt(gray, 2); %Filtro Gaussiano
    
    % 7. ROI
    roi = gray_filtered(y_min:y_max, x_min:x_max); %Retângulo de detecção
    perfil = NaN(1, w_roi);
    % Forte suavização
    roi_filtered = imgaussfilt(roi, 4); % filtro gaussiano em 4
    
    for col = 1:w_roi %calculo das colunas da roi em derivadas
        coluna = double(roi_filtered(:, col));
        % Normaliza
        coluna = (coluna - min(coluna)) / (max(coluna) - min(coluna) + eps);
        % Derivada vertical (diferença entre linhas)
        grad = diff(coluna);
        % Procura pelo maior salto negativo (branco -> preto)
        [~, idx] = min(grad);  % valor mínimo → maior queda 
        perfil(col) = idx;
    end
    
    % Suaviza o perfil para tirar jitter entre colunas
    perfil = movmedian(perfil, 5);

    % Filtro para aberrações nas bordas laterais(excluí as bordas laterais)
    %Ele fica separado porque precisam ser geradas as colunas ainda
    lateral_margin = 0;       % número de colunas nas bordas a serem excluídas
    altura_limite = 100;       % altura máxima aceitável nas bordas
    for col = 1:w_roi
        if (col <= lateral_margin || col >= w_roi - lateral_margin + 1) && perfil(col) > altura_limite
            perfil(col) = NaN;  % ignora aberrações nas pontas
        end
    end


    % Correção de picos anômalos MUITO IMPORTANTE
    %Garante que não vãõ ter muitos ruídos de saltos o valor de 20 evita
    %erros de detecção
    jump_threshold = 25; %
    for i = 2:length(perfil)
        if abs(perfil(i) - perfil(i-1)) > jump_threshold
            perfil(i) = perfil(i-1);
        end
    end

    
    %Detecção e exclusão de frames com aberrações
    if k > 1
        % Diferença absoluta entre colunas atuais e anteriores
        delta_perfil = abs(perfil - perfil_anterior);
        % Ignora se qualquer coluna varia além do permitido
        if any(delta_perfil(~isnan(delta_perfil)) > jump_threshold_temporal)
            fprintf('Ignorando frame %d por variação abrupta temporal.\n', k);
            continue;
        else
            % Atualiza perfil anterior para o próximo frame
            perfil_anterior = perfil;
        end
    end
    

    % Calcula a variação relativa à linha de repouso (com sinal)
    delta_h = y_ref_global - perfil - 315;
    surface_profiles(k, :) = delta_h;
%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%    
    % --- Cálculo do centro de massa mais refinado ---

    left = delta_h(1:mid_col);
    right = delta_h(mid_col+1:end);
    
    if all(~isnan(left)) && all(~isnan(right))
       % Número de colunas (bases)
        L_esq = mid_col;
        L_dir = w_roi - mid_col;
        
        % Alturas dos triângulos
        h_esq = max(left, [], 'omitnan') - min(left, [], 'omitnan');
        h_dir = max(right, [], 'omitnan') - min(right, [], 'omitnan');
        
        % Áreas
        A_esq = 0.5 * L_esq * h_esq;
        A_dir = 0.5 * L_dir * h_dir;
        
        % Centros de massa locais (em coordenadas da ROI)
        x_cm_esq = L_esq / 3;  % começa do 0
        x_cm_dir = (2/3) * L_dir + mid_col;  % começa do meio da ROI
        
        % Centro de massa global (em px dentro da ROI)
        x_cm_global = (A_esq * x_cm_esq + A_dir * x_cm_dir) / (A_esq + A_dir);
        
        % Deslocamento em relação ao centro da ROI (em px)
        deslocamento_cm_px = x_cm_global - (w_roi / 2);
        
        % Conversão para mm
        deslocamento_cm(k) = deslocamento_cm_px * px_to_mm;
    end


    if ~all(isnan(delta_h))
        maior_amp_por_frame(k) = max(delta_h, [], 'omitnan');
        menor_amp_por_frame(k) = min(delta_h, [], 'omitnan');
    end

    % Divide entre esquerda e direita
    left_profiles(k, :) = delta_h(1:mid_col);
    right_profiles(k, :) = delta_h(mid_col+1:end);
    
    % --- NOVOS SINAIS: Amplitude com sinal em torno de zero ---
    % Lado esquerdo
    % Amplitude com sinal - lado esquerdo
    left_k = left_profiles(k, :);
    if ~all(isnan(left_k))
        [~, idx] = max(abs(left_k));  % índice do maior valor absoluto

        amp_left_time(k) = left_k(idx) * px_to_mm;  % mantém o sinal real
    end
    
    % Amplitude com sinal - lado direito
    right_k = right_profiles(k, :);
    if ~all(isnan(right_k))
        [~, idx] = max(abs(right_k));  % índice do maior valor absoluto
        amp_right_time(k) = right_k(idx) * px_to_mm;  % mantém o sinal real
    end

    % % Exibição com superfície e linha de base
    imshow(roi); hold on;
    plot(1:w_roi, perfil, 'r', 'LineWidth', 2);  % superfície
    yline(y_ref_local, 'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2); % linha base
    xline(mid_col, 'Color', [0 1 0], 'LineStyle', '--');  % eixo vertical do meio
    cm_coluna = mid_col + deslocamento_cm(k) / px_to_mm;
    plot(cm_coluna, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6);  % bolinha azul no CM
    title(sprintf('Frame %d de %d', k, nFrames));
    drawnow; hold off;
end

% % Cálculo da amplitude máxima por coluna
% max_amp = max(surface_profiles, [], 1, 'omitnan');
% min_amp = min(surface_profiles, [], 1, 'omitnan');
% amplitude_total = max_amp - min_amp;
% 
% % Cálculo da amplitude por lado
% amp_max_left = max(left_profiles, [], 1, 'omitnan');
% amp_min_left = min(left_profiles, [], 1, 'omitnan');
% amplitude_left = amp_max_left - amp_min_left;
% 
% amp_max_right = max(right_profiles, [], 1, 'omitnan');
% amp_min_right = min(right_profiles, [], 1, 'omitnan');
% amplitude_right = amp_max_right - amp_min_right;

% Conversão para milímetros
maior_amp_mm = (maior_amp_por_frame * px_to_mm);
menor_amp_mm = (menor_amp_por_frame * px_to_mm);

% Média da maior amplitude ao longo do tempo (em mm)
media_maior_amp_mm = mean(maior_amp_mm(~isnan(maior_amp_mm)));

% Média do deslocamento do centro de massa ao longo do tempo (em mm)
media_deslocamento_cm_array(j) = mean(deslocamento_cm(~isnan(deslocamento_cm)));

fprintf('Média da maior amplitude (máximo por frame): %.2f mm\n', media_maior_amp_mm);

% % Gráfico da superfície livre
% f1 = figure('Visible', 'off');;
% subplot(3,1,1);
% plot(1:w_roi, amplitude_total, 'k');
% title('Amplitude total (ambos os lados)');
% ylabel('Amplitude (px)'); grid on;
% 
% subplot(3,1,2);
% plot(1:mid_col, amplitude_left, 'b');
% title('Amplitude Lado Esquerdo');
% ylabel('Amplitude (px)'); grid on;
% 
% subplot(3,1,3);
% plot(1:(w_roi - mid_col), amplitude_right, 'r');
% title('Amplitude Lado Direito');
% xlabel('Colunas'); ylabel('Amplitude (px)'); grid on;
% saveas(f1, fullfile(output_folder, ["amp_05_freq_"+freq(j)+"_superficie.png"]));


% Tempo em segundos
tempo = (1:nFrames) / video.FrameRate;

% Corrige deslocamento: centraliza os sinais ao redor de zero
amp_left_time_corrigido = amp_left_time - mean(amp_left_time(~isnan(amp_left_time)));
amp_right_time_corrigido = amp_right_time - mean(amp_right_time(~isnan(amp_right_time)));

% --- NOVO GRÁFICO: Amplitude com sinal AO REDOR DE ZERO ao longo do tempo ---
f2 = figure('Visible', 'off');;
subplot(2,1,1);
plot(tempo, amp_left_time_corrigido, 'b');
hold on
plot(tempo, amp_left_time_corrigido, 'b.');
xlabel('Tempo (s)');
ylabel('Amplitude com sinal (mm)');
title('Variation de Amplitude positive à Gauche');
grid on;

subplot(2,1,2);
plot(tempo, amp_right_time_corrigido, 'r');
hold on
plot(tempo, amp_right_time_corrigido, 'r.');
xlabel('Tempo (s)');
ylabel('Amplitude com sinal (mm)');
title('Variation de Amplitude Positive à Droite');
grid on;
saveas(f2, fullfile(output_folder, ["amp_05_freq_"+freq(j)+"_picos.png"]));

% Plota das séries temporais dos vales e dos picos
f3 = figure('Visible', 'off');;
plot(tempo, maior_amp_mm, 'g'); hold on;
plot(tempo, menor_amp_mm, 'm');
xlabel('Tempo (s)');
ylabel('Amplitude (mm)');
title(["Amplitude Supèrieur et Infèrieur frèquence" + freq(j)]);
legend('Supèrieur', 'Infèrieur');
grid on;

media_maior_amp_mm_array(j) = mean(maior_amp_mm(~isnan(maior_amp_mm)));
media_menor_amp_mm_array(j) = mean(menor_amp_mm(~isnan(menor_amp_mm)));

media_altura_mm_array(j) = media_maior_amp_mm_array(j) - media_menor_amp_mm_array(j);

saveas(f3, fullfile(output_folder,["amp_05_freq_"+freq(j)+"_maior_menor.png"]));

f5 = figure('visible', 'off');
plot(tempo, deslocamento_cm, 'k');
xlabel('Tempo (s)');
ylabel('Deslocamento do Centro de Massa (mm)');
title('Oscilação Horizontal do Centro de Massa');
grid on;

saveas(f5, fullfile(output_folder,["amp_05_freq_"+freq(j)+"_deslocamento_CM.png"]));


data_amp_left_right = [tempo', amp_left_time, amp_right_time];
data_maior_menor = [tempo', maior_amp_mm, menor_amp_mm];
data_amp_left_right_corrigido = [tempo',amp_left_time_corrigido,amp_right_time_corrigido];
save(fullfile(output_folder_dat, "dados_maior_menor_amp"+freq(j)+".dat"), 'data_maior_menor', '-ascii');
save(fullfile(output_folder_dat, "dados_amp_left_right"+freq(j)+".dat"), 'data_amp_left_right', '-ascii');
save(fullfile(output_folder_dat, "dados_amp_left_right_corrigido"+freq(j)+".dat"), 'data_amp_left_right_corrigido', '-ascii');

close all
clear maior_amp_mm menor_amp_mm amp_left_time_corrigido amp_right_time_corrigido surface_profiles left_profiles right_profiles video nFrames
end

freq_num = [0.5, 1, 1.5, 2, 2.5, 2.75, 2.9, 3, 3.1, 3.25, 3.5, 4, 4.5, 5];
f4 = figure('Visible', 'on');
hold on;
plot(freq_num, media_maior_amp_mm_array, 'g-o', 'LineWidth', 2);
plot(freq_num, media_menor_amp_mm_array, 'm-s', 'LineWidth', 2);
xlabel('Vídeo');
ylabel('Amplitude média (mm)');
title('Comparação das Médias das Maiores e Menores Amplitudes');
legend('Maior amplitude média', 'Menor amplitude média');
grid on;

saveas(f4, fullfile(output_folder, ["amplitudes_05_grafico_das_frequencias.png"]));

f6 = figure('Visible', 'on');
plot(freq_num, media_deslocamento_cm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Deslocamento médio do CM (mm)');
title('Deslocamento Médio do Centro de Massa por Frequência');
grid on;

saveas(f6, fullfile(output_folder, ["amplitudes_05_media_deslocamento_cm.png"]));

f7 = figure('Visible', 'on');
plot(freq_num, media_altura_mm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Altura média(mm)');
title('Altura média pela frequência');
grid on;

saveas(f7, fullfile(output_folder, ["amplitudes_05_media_das_alturas.png"]));


data_media_deslocamento_cm = [freq_num', media_deslocamento_cm_array];
data_media_altura = [freq_num', media_altura_mm_array];
data_media_maior_menor = [freq_num', media_maior_amp_mm_array, media_menor_amp_mm_array];

save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento_cm', '-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"), 'data_media_maior_menor', '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"), 'data_media_altura', '-ascii');

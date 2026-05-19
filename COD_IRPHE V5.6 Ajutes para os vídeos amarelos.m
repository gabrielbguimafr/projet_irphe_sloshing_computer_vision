clear all; close all;

% ROI fixa
y_min = 990; y_max = 2000;
x_min = 435;  x_max = 1515;

w_roi = x_max - x_min + 1;
h_roi = y_max - y_min + 1;

% Linha de referência (horizontal) no meio da ROI
nivel_agua_original = 1471;
y_ref_local = nivel_agua_original - y_min + 1
y_ref_global = nivel_agua_original;

search_window = 400;  % Valor de procura para perfil A SEARCH_WINDOW DEVE SER ALTA PARA CASOS DE GRANDE RESSONÂNCIA
y_search_min = max(1, y_ref_local - search_window);
y_search_max = min(h_roi, y_ref_local + search_window);

% Entrada de arquivos, paths
freq = {'0900','0905', '0910', '0915', '0920', '0925', '0930', '0935', '0940', '0945', '0950', '0955', '0960', ...
    '0970', '0980', '0990', '1000', '1010'};

output_folder = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\imagens\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\dados_brutos\';

% Vetores das médias de altura e amplitude
media_maior_amp_mm_array = zeros(length(freq),1);
media_menor_amp_mm_array = zeros(length(freq),1);
media_altura_mm_array = zeros(length(freq),1);

% Média do deslocamento do CM
media_deslocamento_cm_array = zeros(length(freq), 1);

for j= 1:length(freq)

% Carrega vídeo
nom_video = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\064_"+freq(j)+".mp4"];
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
px_to_mm = 0.437062937;             %% No final vamos multiplicar, então temos que achar quantos mm tem em um pixel. 570px para 500mm

jump_threshold_temporal = 300; %700;  % valor aonde será excluído o frame se ultrapassar
perfil_anterior = NaN(1, w_roi);  % Array que armazena o perfil anterior para comparar com o atual(sistema de filtro)

maior_amp_por_frame = NaN(nFrames, 1);
menor_amp_por_frame = NaN(nFrames, 1);

% Inicializa vetor para guardar a posição horizontal do tanque
posicao_tanque_time = NaN(nFrames, 1);

for k = 1:nFrames
    frame = read(video, k);

    % --- PROCESSAMENTO POR BORDAS (Canny) ---
    
    % 1. Canal Vermelho
    gray = frame(:, :, 1);
    
    % 2. ROI
    roi_gray = gray(y_min:y_max, x_min:x_max);
    
    % --- CORREÇÃO DO ERRO ---
    % Define a variável 'roi' para que o imshow(roi) lá no final funcione
    roi = roi_gray; 
    % ------------------------
    
    % 3. Suavização (Prepara para o Canny)
    roi_filtered = imgaussfilt(roi_gray, 2);
    
    % 4. DETECÇÃO DE BORDAS (CANNY)
    % Procura a "risca" da superfície, ignorando se a água é transparente.
    bw_edges = edge(roi_filtered, 'Canny', [0.02 0.1]);
    
    % 5. Limpeza de Bordas Verticais (Paredes)
    % Dilata linhas horizontais para conectá-las
    se_horiz = strel('line', 5, 0); 
    bw_dilated = imdilate(bw_edges, se_horiz); 
    
    % Remove sujeiras pontuais (ruído)
    bw = bwareaopen(bw_dilated, 50);
    
    % --- RASTREAMENTO E RECONSTRUÇÃO ---
    
    perfil_temp = NaN(1, w_roi);
    
    for col = 1:w_roi
        % Procura a PRIMEIRA borda de cima para baixo
        idx = find(bw(:, col), 1, 'first');
        
        if ~isempty(idx)
            perfil_temp(col) = idx;
        else
            perfil_temp(col) = NaN;
        end
    end

    % --- FILTRAGEM E INTERPOLAÇÃO ---
    
    % 1. Remove outliers (Pontos perdidos no fundo)
    % Se a detecção cair abruptamente, o movmedian ignora.
    perfil_temp = filloutliers(perfil_temp, 'linear', 'movmedian', 30);
    
    % 2. Preenche os buracos com curva suave
    perfil = fillmissing(perfil_temp, 'pchip');
    
    % 3. Preenchimento final das pontas
    perfil = fillmissing(perfil, 'nearest');
    
    % --- ATUALIZAÇÃO PARA O CENTRO DE MASSA ---
    % Estima onde o tanque começa e termina baseado nas bordas encontradas
    cols_validas = find(~isnan(perfil));
    if ~isempty(cols_validas)
        x_tank_start = cols_validas(1);
        x_tank_end = cols_validas(end);
    end
    
    % --- FIM DO PROCESSAMENTO ---

    % Suaviza o perfil para tirar jitter entre colunas
    perfil = movmedian(perfil, 5);

    % Correção de picos anômalos MUITO IMPORTANTE
    %Garante que não vãõ ter muitos ruídos de saltos o valor de 200 evita
    %erros de detecção
    jump_threshold = 200;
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
    
    %%%%%%% centro do tanque dinâmico %%%%%%%%%%%%%%%
    % 1. Recalcula o CENTRO DO TANQUE para este frame (Dinâmico)
    % Usamos a variável local 'mid_col_frame' para não confundir com o valor fixo antigo
    if exist('x_tank_start', 'var') && exist('x_tank_end', 'var')
        mid_col_frame = round((x_tank_start + x_tank_end) / 2);
    else
        mid_col_frame = round(w_roi / 2); % Fallback se o rastreio falhar
    end
    
    % 2. Calcula a variação relativa à linha de repouso
    delta_h = y_ref_local - perfil;
    surface_profiles(k, :) = delta_h;

    % 3. Separa os sinais da esquerda e direita (TEMPORÁRIOS)
    % Não salvamos mais em 'left_profiles' global para evitar o erro de tamanho
    if ~isnan(mid_col_frame) && mid_col_frame > 1 && mid_col_frame < w_roi
        left_signal_atual = delta_h(1:mid_col_frame);
        right_signal_atual = delta_h(mid_col_frame+1:end);
    else
        left_signal_atual = NaN;
        right_signal_atual = NaN;
    end
    
    if exist('mid_col_frame', 'var')
        % Salva a posição do centro do tanque (em pixels)
        posicao_tanque_time(k) = mid_col_frame;
    end

 % --- CÁLCULO FÍSICO DO CENTRO DE MASSA (MÉTODO DA INTEGRAÇÃO) ---
    
    % Precisamos da altura estática da coluna d'água em PIXELS
    % Você disse que a altura é 40cm (400mm).
    altura_estatica_mm = 400; 
    altura_estatica_px = altura_estatica_mm / px_to_mm;

    % Verifica se o tanque foi detectado corretamente
    if exist('x_tank_start', 'var') && exist('x_tank_end', 'var') && ~isnan(mid_col_frame)
        
        % 1. Recortar apenas a região DENTRO do tanque
        % (Ignora o zero padding ou NaN fora do tanque)
        indices_tanque = x_tank_start:x_tank_end;
        
        % Garante que os índices estão dentro dos limites do array
        indices_tanque = indices_tanque(indices_tanque > 0 & indices_tanque <= w_roi);
        
        % Pega o perfil de elevação (eta) apenas nessa região
        % delta_h > 0 (Onda/Crista), delta_h < 0 (Vale)
        eta_perfil = delta_h(indices_tanque);
        
        % 2. Definir o vetor de posições X relativo ao CENTRO DO TANQUE
        % x = 0 é exatamente no mid_col_frame (meio do tanque móvel)
        x_coords_px = indices_tanque - mid_col_frame;
        
        % 3. Calcular a altura total da coluna de água em cada pixel
        % H_total = H_estatico + Variação(eta)
        % Se eta for muito negativo (fundo do tanque exposto), limitamos a 0.
        coluna_agua_px = altura_estatica_px + eta_perfil;
        coluna_agua_px(coluna_agua_px < 0) = 0; % Segurança física
        
        % Remove NaNs para não quebrar a soma
        valid_idx = ~isnan(coluna_agua_px);
        x_coords_px = x_coords_px(valid_idx);
        coluna_agua_px = coluna_agua_px(valid_idx);
        
        if ~isempty(coluna_agua_px)
            % 4. Cálculo do Momento e Área (Massa)
            % Momento = Soma de (Distância_X * Altura_Massa)
            momento_total = sum(x_coords_px .* coluna_agua_px);
            
            % Massa Total (Área sob a curva)
            area_total = sum(coluna_agua_px);
            
            % 5. Posição do CM em pixels (relativo ao centro)
            x_cm_px = momento_total / area_total;
            
            % 6. Converter para mm
            deslocamento_cm(k) = x_cm_px * px_to_mm;
        else
            deslocamento_cm(k) = NaN;
        end
    else
        deslocamento_cm(k) = NaN;
    end

%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
    % 5. Guarda máximos e mínimos globais do frame
    if ~all(isnan(delta_h))
        maior_amp_por_frame(k) = max(delta_h, [], 'omitnan');
        menor_amp_por_frame(k) = min(delta_h, [], 'omitnan');
    end

    % 6. Guarda a Amplitude Máxima de cada lado (pico positivo ou negativo)
    % Lado esquerdo
    if ~all(isnan(left_signal_atual))
        [~, idx] = max(abs(left_signal_atual)); 
        amp_left_time(k) = left_signal_atual(idx) * px_to_mm; 
    end
    
    % Lado direito
    if ~all(isnan(right_signal_atual))
        [~, idx] = max(abs(right_signal_atual)); 
        amp_right_time(k) = right_signal_atual(idx) * px_to_mm; 
    end

    % 7. Exibição (Plot)
    imshow(roi); hold on;
    plot(1:w_roi, perfil, 'r', 'LineWidth', 2);  % superfície
    yline(y_ref_local, 'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2); % linha base
    
    % Mostra a linha verde no meio do tanque (que se move)
    xline(mid_col_frame, 'Color', [0 1 0], 'LineStyle', '--');  
    
    % Bolinha azul no CM
    if ~isnan(deslocamento_cm(k))
        % Para plotar na imagem, somamos de volta o mid_col_frame
        cm_coluna_plot = mid_col_frame + (deslocamento_cm(k) / px_to_mm);
        
        % Plota
        plot(cm_coluna_plot, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6); 
    end
    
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
maior_amp_mm = (maior_amp_por_frame * px_to_mm) ;
menor_amp_mm = (menor_amp_por_frame * px_to_mm) ;

% Média da maior amplitude ao longo do tempo (em mm)
media_maior_amp_mm = mean(maior_amp_mm(~isnan(maior_amp_mm)));

% Média do deslocamento do centro de massa ao longo do tempo (em mm)
media_deslocamento_cm_array(j) = mean(deslocamento_cm(~isnan(deslocamento_cm)));

fprintf('Média da maior amplitude: %.2f mm\n', media_maior_amp_mm);
fprintf('Média da menor amplitude: %.2f mm\n', media_menor_amp_mm_array);
fprintf('Média da deslocamento: %.2f mm\n', media_deslocamento_cm_array);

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
xticks(0:10:max(tempo))
ylabel('Amplitude com sinal (mm)');
title('Variation de Amplitude positive à Gauche');
grid on;

subplot(2,1,2);
plot(tempo, amp_right_time_corrigido, 'r');
hold on
plot(tempo, amp_right_time_corrigido, 'r.');
xlabel('Tempo (s)');
xticks(0:10:max(tempo))
ylabel('Amplitude com sinal (mm)');
title('Variation de Amplitude Positive à Droite');
grid on;
saveas(f2, fullfile(output_folder, ["amp_064_freq_"+freq(j)+"_picos.png"]));

% Plota das séries temporais dos vales e dos picos
f3 = figure('Visible', 'on');;
plot(tempo, maior_amp_mm, 'g'); hold on;
plot(tempo, menor_amp_mm, 'm');
xlabel('Tempo (s)');
xticks(0:10:max(tempo))
ylabel('Amplitude (mm)');
title(["Amplitude Supèrieur et Infèrieur frèquence" + freq(j)]);
legend('Supèrieur', 'Infèrieur');
grid on;

media_maior_amp_mm_array(j) = mean(maior_amp_mm(~isnan(maior_amp_mm)));
media_menor_amp_mm_array(j) = mean(menor_amp_mm(~isnan(menor_amp_mm)));

media_altura_mm_array(j) = media_maior_amp_mm_array(j) - media_menor_amp_mm_array(j);

saveas(f3, fullfile(output_folder,["amp_064_freq_"+freq(j)+"_maior_menor.png"]));

f5 = figure('visible', 'off');
plot(tempo, deslocamento_cm, 'k');
xlabel('Tempo (s)');
xticks(0:10:max(tempo))
ylabel('Deslocamento do Centro de Massa (mm)');
title('Oscilação Horizontal do Centro de Massa');
grid on;

saveas(f5, fullfile(output_folder,["amp_064_freq_"+freq(j)+"_deslocamento_CM.png"]));

% --- ANÁLISE DO MOVIMENTO DO TANQUE (NOVO) ---

% 1. Converter de Pixels para Milímetros
% (Assumindo que px_to_mm horizontal é igual ao vertical)
posicao_tanque_mm = posicao_tanque_time * px_to_mm;

% 2. Centralizar em Zero (Remover o deslocamento estático)
% Isso mostra a oscilação: ex. vai de -20mm a +20mm
posicao_tanque_mm_zero = posicao_tanque_mm - mean(posicao_tanque_mm(~isnan(posicao_tanque_mm)));

% 3. Gráfico do Movimento do Tanque vs Onda
f_tanque = figure('Visible', 'on');
% plot(tempo, posicao_tanque_mm_zero, 'k--', 'LineWidth', 1.5); hold on;
plot(tempo, deslocamento_cm, 'b', 'LineWidth', 1);
xlabel('Tempo (s)');
ylabel('Deslocamento (mm)');
legend('Movimento do Tanque (Excitação)', 'Centro de Massa do Fluido (Resposta)');
title('Comparação: Tanque vs Fluido');
grid on;
saveas(f_tanque, fullfile(output_folder, ["movimento_cm_064_"+freq(j)+".png"]));

p_tanque = figure('Visible', 'on');
plot(tempo, posicao_tanque_mm_zero, 'k', 'LineWidth', 1.5); hold on;
% plot(tempo, deslocamento_cm, 'b', 'LineWidth', 1);
xlabel('Tempo (s)');
ylabel('Deslocamento (mm)');
legend('Movimento do Tanque (Excitação)');
title('Comparação: Tanque vs Fluido');
grid on;
saveas(p_tanque, fullfile(output_folder, ["movimento_tanque_064_"+freq(j)+".png"]));

% 4. Salvar nos dados
% Adicione a coluna do tanque no arquivo de dados que você já salva
data_com_tanque = [tempo', deslocamento_cm, posicao_tanque_mm_zero];
save(fullfile(output_folder_dat, "dados_movimento_cm"+freq(j)+".dat"), 'data_com_tanque', '-ascii');

close all
clear maior_amp_mm menor_amp_mm amp_left_time_corrigido amp_right_time_corrigido surface_profiles left_profiles right_profiles video nFrames
end

freq_num = [0.900, 0.905, 0.910, 0.915, 0.920, 0.925, 0.930, 0.935, 0.940, 0.945, 0.950, 0.955, 0.960, 0.970, 0.980, 0.990, 1.000, 1.010];
f4 = figure('Visible', 'on');
hold on;
plot(freq_num, media_maior_amp_mm_array, 'g-o', 'LineWidth', 2);
plot(freq_num, media_menor_amp_mm_array, 'm-s', 'LineWidth', 2);
xlabel('Vídeo');
ylabel('Amplitude média (mm)');
title('Comparação das Médias das Maiores e Menores Amplitudes');
legend('Maior amplitude média', 'Menor amplitude média');
grid on;

saveas(f4, fullfile(output_folder, ["amplitudes_064_grafico_das_frequencias.png"]));

f6 = figure('Visible', 'on');
plot(freq_num, media_deslocamento_cm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Deslocamento médio do CM (mm)');
title('Deslocamento Médio do Centro de Massa por Frequência');
grid on;

saveas(f6, fullfile(output_folder, ["amplitudes_064_media_deslocamento_cm.png"]));

f7 = figure('Visible', 'on');
plot(freq_num, media_altura_mm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Altura média(mm)');
title('Altura média pela frequência');
grid on;

saveas(f7, fullfile(output_folder, ["amplitudes_064_media_das_alturas.png"]));

data_media_deslocamento_cm = [freq_num', media_deslocamento_cm_array];
data_media_altura = [freq_num', media_altura_mm_array];
data_media_maior_menor = [freq_num', media_maior_amp_mm_array, media_menor_amp_mm_array];

save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento_cm', '-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"), 'data_media_maior_menor', '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"), 'data_media_altura', '-ascii');

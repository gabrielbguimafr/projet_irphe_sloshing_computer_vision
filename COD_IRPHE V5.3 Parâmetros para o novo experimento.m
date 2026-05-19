clear all; close all;

% ROI fixa
y_min = 500; y_max = 1016;
x_min = 250;  x_max = 900;

w_roi = x_max - x_min + 1;
h_roi = y_max - y_min + 1;

% Linha de referência (horizontal) no meio da ROI
nivel_agua_original = 780;
y_ref_local = nivel_agua_original - y_min + 1
y_ref_global = nivel_agua_original;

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
px_to_mm = 0.877192982;             %% No final vamos multiplicar, então temos que achar quantos mm tem em um pixel. 570px para 500mm

jump_threshold_temporal = 300; %700;  % valor aonde será excluído o frame se ultrapassar
perfil_anterior = NaN(1, w_roi);  % Array que armazena o perfil anterior para comparar com o atual(sistema de filtro)

maior_amp_por_frame = NaN(nFrames, 1);
menor_amp_por_frame = NaN(nFrames, 1);

% Inicializa vetor para guardar a posição horizontal do tanque
posicao_tanque_time = NaN(nFrames, 1);

for k = 1:nFrames
    frame = read(video, k);  % Lê o frame original RGB

    % 1. Extração do Canal Azul (Melhor contraste para fluido amarelo/verde)
    % Em vez de rgb2gray, usamos apenas o canal Azul.
    % O fluido verde absorve o azul (fica escuro), o fundo branco reflete (fica claro).
    blue_channel = frame(:, :, 3); 
    
    % Trabalharemos com o canal azul como nossa imagem em tons de cinza
    gray = blue_channel; 

    % 2. Ajuste de Contraste (Opcional, mas recomendado)
    % Aumenta a diferença entre o claro (ar) e o escuro (fluido)
    gray = imadjust(gray, [], [], 3);

    % 3. Binarização / Máscara (Substitui a lógica de saturação antiga)
    % Como o fundo é muito brilhante no canal azul e o fluido é escuro,
    % podemos limpar o ruído do fundo forçando tudo o que é muito claro a ser branco puro.
    % Ajuste o valor '200' se necessário (olhe o histograma se puder).
    background_mask = gray > 100; 
    gray(background_mask) = 255; 
    
    % 4. Suavização (Mantida do seu código original)
    gray_filtered = imgaussfilt(gray, 2); 
    
    % 5. ROI (Importante: Você deve atualizar as coordenadas x_min, etc. lá em cima)
    roi = gray_filtered(y_min:y_max, x_min:x_max);    
    perfil = NaN(1, w_roi);
    % Forte suavização
    roi_filtered = imgaussfilt(roi, 4); % filtro gaussiano em 4
    
    % --- INICIO DO NOVO MÉTODO (SOLUÇÃO 3) ---
    
    % 1. Cria uma máscara binária (Preto e Branco)
    % Se o fluido for ESCURO e o fundo CLARO:
    % Tudo que for menor que 80 vira '1' (Fluido), o resto '0' (Ar).
    % Ajuste o valor '80' olhando a intensidade média do seu fluido.
    bw = roi_filtered < 150; 

    % 2. Filtra para manter APENAS a maior massa de água
    % Isso remove gotas soltas, sujeira no teto ou ruído
    bw_limpa = bwareafilt(bw, 1); 

    % --- RASTREAMENTO DINÂMICO DO TANQUE ---
    
    % 1. Identifica quais colunas contêm o "bloco" de água
    % 'any' verifica se existe algum pixel branco na coluna vertical
    colunas_com_agua = any(bw_limpa, 1); 
    
    % Encontra o primeiro e o último índice onde a água aparece
    idx_cols = find(colunas_com_agua);
    
    if ~isempty(idx_cols)
        x_tank_start = idx_cols(1);   % Borda esquerda real do fluido
        x_tank_end = idx_cols(end);   % Borda direita real do fluido
        
        % 2. Recalcula o CENTRO DO TANQUE para este frame
        % Isso é crucial para seus cálculos de Esquerda vs Direita
        mid_col = round((x_tank_start + x_tank_end) / 2);
        
        % 3. Define as Zonas Mortas RELATIVAS à posição atual do tanque
        % Em vez de apagar os primeiros 40px da imagem, apagamos 
        % 40px a partir de onde o tanque começa.
        margem_seguranca = 10; 
        limite_esq = x_tank_start + margem_seguranca;
        limite_dir = x_tank_end - margem_seguranca;
    else
        % Fallback caso o frame esteja todo preto (erro de detecção)
        limite_esq = 1; limite_dir = w_roi;
    end

    % 4. Loop de detecção inteligente
    % Só percorre as colunas onde sabemos que existe água válida
    for col = 1:w_roi
        
        % Se a coluna estiver fora do tanque ou na zona morta das paredes:
        if col < limite_esq || col > limite_dir
            perfil(col) = NaN; % Ignora
        else
            % Busca normal
            idx = find(bw_limpa(:, col), 1, 'first');
            if isempty(idx)
                perfil(col) = NaN;
            else
                perfil(col) = idx;
            end
        end
    end
    
    % --- FIM DO BLOCO DE RASTREAMENTO ---

    % Suaviza o perfil para tirar jitter entre colunas
    perfil = movmedian(perfil, 5);

    % Correção de picos anômalos MUITO IMPORTANTE
    %Garante que não vãõ ter muitos ruídos de saltos o valor de 20 evita
    %erros de detecção
    jump_threshold = 200; %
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
    
    % 1. Recalcula o CENTRO DO TANQUE para este frame (Dinâmico)
    % Usamos a variável local 'mid_col_frame' para não confundir com o valor fixo antigo
    if exist('x_tank_start', 'var') && exist('x_tank_end', 'var')
        mid_col_frame = round((x_tank_start + x_tank_end) / 2);
    else
        mid_col_frame = round(w_roi / 2); % Fallback se o rastreio falhar
    end
    
    % 2. Calcula a variação relativa à linha de repouso
    delta_h = y_ref_global - perfil - 315;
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

    % ... (Dentro do loop, logo após calcular mid_col_frame) ...
    
    if exist('mid_col_frame', 'var')
        % Salva a posição do centro do tanque (em pixels)
        posicao_tanque_time(k) = mid_col_frame;
    end
    
    % ... (Continua o código normal) ...
%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
    % 4. Cálculo do Centro de Massa (CM) usando os sinais locais
    if all(~isnan(left_signal_atual)) && all(~isnan(right_signal_atual))
        % Larguras das bases
        L_esq = length(left_signal_atual);
        L_dir = length(right_signal_atual);
        
        % Alturas (Amplitude total)
        h_esq = max(left_signal_atual, [], 'omitnan') - min(left_signal_atual, [], 'omitnan');
        h_dir = max(right_signal_atual, [], 'omitnan') - min(right_signal_atual, [], 'omitnan');
        
        % Áreas aproximadas
        A_esq = 0.5 * L_esq * h_esq;
        A_dir = 0.5 * L_dir * h_dir;
        
        % Centros de massa locais
        x_cm_esq = L_esq / 3; 
        x_cm_dir = (2/3) * L_dir + mid_col_frame; 
        
        % Centro de massa global (em px dentro da ROI)
        if (A_esq + A_dir) > 0
            x_cm_global = (A_esq * x_cm_esq + A_dir * x_cm_dir) / (A_esq + A_dir);
            
            % Deslocamento em relação ao MEIO DO TANQUE ATUAL
            deslocamento_cm_px = x_cm_global - mid_col_frame; 
            
            % Conversão para mm
            deslocamento_cm(k) = deslocamento_cm_px * px_to_mm;
        end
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
        cm_coluna = mid_col_frame + deslocamento_cm(k) / px_to_mm;
        plot(cm_coluna, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6); 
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
maior_amp_mm = (maior_amp_por_frame * px_to_mm);
menor_amp_mm = (menor_amp_por_frame * px_to_mm);

% Média da maior amplitude ao longo do tempo (em mm)
media_maior_amp_mm = mean(maior_amp_mm(~isnan(maior_amp_mm)));

% Média do deslocamento do centro de massa ao longo do tempo (em mm)
media_deslocamento_cm_array(j) = mean(deslocamento_cm(~isnan(deslocamento_cm)));

fprintf('Média da maior amplitude: %.2f mm\n', media_maior_amp_mm);
fprintf('Média da menor amplitude: %.2f mm\n', media_menor_amp_mm_array);
fprintf('Média da deslocamento: %.2f mm\n', media_deslocamento_cm_array);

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


% data_amp_left_right = [tempo', amp_left_time, amp_right_time];
% data_maior_menor = [tempo', maior_amp_mm, menor_amp_mm];
% data_amp_left_right_corrigido = [tempo',amp_left_time_corrigido,amp_right_time_corrigido];
% save(fullfile(output_folder_dat, "dados_maior_menor_amp"+freq(j)+".dat"), 'data_maior_menor', '-ascii');
% save(fullfile(output_folder_dat, "dados_amp_left_right"+freq(j)+".dat"), 'data_amp_left_right', '-ascii');
% save(fullfile(output_folder_dat, "dados_amp_left_right_corrigido"+freq(j)+".dat"), 'data_amp_left_right_corrigido', '-ascii');

close all
clear maior_amp_mm menor_amp_mm amp_left_time_corrigido amp_right_time_corrigido surface_profiles left_profiles right_profiles video nFrames
end

% --- ANÁLISE DO MOVIMENTO DO TANQUE (NOVO) ---

% 1. Converter de Pixels para Milímetros
% (Assumindo que px_to_mm horizontal é igual ao vertical)
posicao_tanque_mm = posicao_tanque_time * px_to_mm;

% 2. Centralizar em Zero (Remover o deslocamento estático)
% Isso mostra a oscilação: ex. vai de -20mm a +20mm
posicao_tanque_mm_zero = posicao_tanque_mm - mean(posicao_tanque_mm(~isnan(posicao_tanque_mm)));

% 3. Gráfico do Movimento do Tanque vs Onda
f_tanque = figure('Visible', 'on');
plot(tempo, posicao_tanque_mm_zero, 'k--', 'LineWidth', 1.5); hold on;
plot(tempo, deslocamento_cm, 'b', 'LineWidth', 1);
xlabel('Tempo (s)');
ylabel('Deslocamento (mm)');
legend('Movimento do Tanque (Excitação)', 'Centro de Massa do Fluido (Resposta)');
title('Comparação: Tanque vs Fluido');
grid on;
saveas(f_tanque, fullfile(output_folder, ["movimento_tanque_vs_fluido_"+freq(j)+".png"]));

% 4. Salvar nos dados
% Adicione a coluna do tanque no arquivo de dados que você já salva
data_com_tanque = [tempo', deslocamento_cm, posicao_tanque_mm_zero];
save(fullfile(output_folder_dat, "dados_tanque_vs_fluido"+freq(j)+".dat"), 'data_com_tanque', '-ascii');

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

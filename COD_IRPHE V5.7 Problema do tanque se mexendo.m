clear all; close all;

% ROI fixa
y_min = 990; y_max = 2000;
x_min = 435;  x_max = 1515;

w_roi = x_max - x_min + 1;
h_roi = y_max - y_min + 1;

% --- ROI SECUNDÁRIA (PONTOS DE RASTREAMENTO) ---
% Coordenadas relativas à imagem original para achar os pontos no fundo
y_dot_min = 1848;  % Ajuste para pegar a área dos pontos (olhando suas fotos)
y_dot_max = 1951; 
x_dot_min = x_min; % Mesma largura da ROI principal
x_dot_max = x_max;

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

% Variáveis de estado (fora do loop)
    ref_dots_x = NaN; 
    posicao_anterior_tanque = 0; 
    
    % Filtro de movimento suave
    buffer_movimento = zeros(1, 5); % Média móvel dos últimos 5 frames
    
% Variáveis de estado
    ref_dots_x = NaN; 
    posicao_anterior_tanque = 0; 
    
    % Memória para estabilização da superfície
    perfil_anterior = NaN(1, w_roi);
    ultimo_perfil_valido = NaN(1, w_roi);
    
    last_cx_L = NaN;
    last_cx_R = NaN;
    for k = 1:nFrames
        frame = read(video, k);
        gray = frame(:, :, 1); 

       % ==========================================================
        % PARTE 1: RASTREAMENTO DO TANQUE (DIVIDIR E CONQUISTAR)
        % ==========================================================
        
        roi_dots = gray(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
        [h_d, w_d] = size(roi_dots);
        half_w = floor(w_d / 2);
        
        % 1. Divide a imagem em Esquerda e Direita
        roi_L = roi_dots(:, 1:half_w);
        roi_R = roi_dots(:, half_w+1:end);
        
        % --- FUNÇÃO DE BUSCA LOCAL (Processa cada lado separado) ---
        % Ajuste este valor se continuar pegando sujeira (ex: 25 ou 30)
        tol_escuro = 30; 
        
        % LADO ESQUERDO
        min_L = double(min(roi_L(:)));
        bin_L = roi_L < (min_L + tol_escuro);
        bin_L = bwareaopen(bin_L, 10); % Remove ruído pontual
        bin_L = imclearborder(bin_L);  % Remove coisas grudadas na borda
        props_L = regionprops(bin_L, 'Centroid', 'Area', 'Eccentricity');
        
        % Filtra por forma (bolinhas) e tamanho
        % Eccentricity: 0 = circulo perfeito, 1 = linha. 
        % Pontos reais sao < 0.8. Manchas costumam ser > 0.8
        idx_valid_L = find([props_L.Area] > 20 & [props_L.Area] < 600 & [props_L.Eccentricity] < 0.9);
        
        centroid_L = [NaN, NaN];
        if ~isempty(idx_valid_L)
            % Pega o maior blob válido deste lado
            [~, idx_max] = max([props_L(idx_valid_L).Area]);
            idx_best = idx_valid_L(idx_max);
            centroid_L = props_L(idx_best).Centroid;
        end
        
        % LADO DIREITO
        min_R = double(min(roi_R(:)));
        bin_R = roi_R < (min_R + tol_escuro);
        bin_R = bwareaopen(bin_R, 10);
        bin_R = imclearborder(bin_R);
        props_R = regionprops(bin_R, 'Centroid', 'Area', 'Eccentricity');
        
        idx_valid_R = find([props_R.Area] > 20 & [props_R.Area] < 600 & [props_R.Eccentricity] < 0.9);
        
        centroid_R = [NaN, NaN];
        if ~isempty(idx_valid_R)
            [~, idx_max] = max([props_R(idx_valid_R).Area]);
            idx_best = idx_valid_R(idx_max);
            c_temp = props_R(idx_best).Centroid;
            % Ajusta coordenada X para o global (somar a metade da largura)
            centroid_R = [c_temp(1) + half_w, c_temp(2)];
        end
        
        % --- VISUALIZAÇÃO DE DEBUG (Crucial para ajustar) ---
        % Mostra o que ele achou na esquerda e na direita combinado
        debug_view = [bin_L, bin_R]; 
        figure(100); imshow(debug_view); 
        title(['L(min):' num2str(min_L) ' | R(min):' num2str(min_R)]);
        % ----------------------------------------------------

        % Lógica de persistência (Se perder um ponto, usa o último conhecido)
        % Inicialize estas variáveis ANTES do loop for k=1:nFrames:
        % last_cx_L = NaN; last_cx_R = NaN;
        
        if ~isnan(centroid_L(1)), last_cx_L = centroid_L(1); end
        if ~isnan(centroid_R(1)), last_cx_R = centroid_R(1); end
        
        center_shift = posicao_anterior_tanque;
        
        % Só calcula se tivermos pelo menos uma leitura válida histórica de cada lado
        if ~isnan(last_cx_L) && ~isnan(last_cx_R)
            current_avg_x = (last_cx_L + last_cx_R) / 2;
            
            if isnan(ref_dots_x)
                ref_dots_x = current_avg_x;
            end
            
            raw_shift = current_avg_x - ref_dots_x;
            
            if abs(raw_shift - posicao_anterior_tanque) < 20
                alpha = 0.3; 
                center_shift = alpha * raw_shift + (1-alpha) * posicao_anterior_tanque;
            end
        end
        
        posicao_anterior_tanque = center_shift;
        posicao_tanque_time(k) = center_shift;
        mid_col_frame = round((w_roi / 2) + center_shift);
        
        % Para o plot final (PARTE 5), precisamos montar a matriz centroids
        % para as bolinhas magentas aparecerem no lugar certo
        centroids = [];
        if ~isnan(centroid_L(1)), centroids = [centroids; centroid_L]; end
        if ~isnan(centroid_R(1)), centroids = [centroids; centroid_R]; end

        % ==========================================================
        % PARTE 2: DETECÇÃO HÍBRIDA (CINZA vs TRANSPARENTE)
        % ==========================================================
        
        roi_gray = gray(y_min:y_max, x_min:x_max);
        
        % --- TENTATIVA 1: MÉTODO SÓLIDO (Preferido) ---
        limites = stretchlim(roi_gray, [0.01 0.99]);
        roi_math = imadjust(roi_gray, limites); 
        nivel = graythresh(roi_math);
        bw_solido = imbinarize(roi_math, nivel);
        bw_solido = ~bw_solido; % Água Branca
        
        % Verifica se achou água suficiente (Área > 20% da ROI)
        area_agua = sum(bw_solido(:));
        modo_transparente = false;
        
        perfil = NaN(1, w_roi);
        
        % SE a área for grande, usamos o Bloco Sólido (é mais estável)
        if area_agua > (w_roi * h_roi * 0.15)
            % Limpeza
            bw_solido = bwareaopen(bw_solido, 200); 
            bw_solido = imclose(bw_solido, strel('line', 150, 0));
            bw_solido = imfill(bw_solido, 'holes'); 
            
            for col = 1:w_roi
                idx = find(bw_solido(:, col), 1, 'first');
                if ~isempty(idx), perfil(col) = idx; end
            end
            
        else
            % --- TENTATIVA 2: MÉTODO DE BORDAS (Fallback para Transparente) ---
            modo_transparente = true;
            
            % Suaviza para reduzir ruído
            roi_edge = imgaussfilt(roi_gray, 3);
            bw_edges = edge(roi_edge, 'Canny', [0.02 0.1]);
            
            % Peneira Horizontal (Só linhas deitadas)
            bw_edges = imopen(bw_edges, strel('line', 20, 0));
            
            % Procura a borda PERTO de onde a água estava antes (Janela de Busca)
            % Isso impede que a linha pule para o teto ou fundo
            % Procura a borda PERTO de onde a água estava antes (Janela de Busca)
            if all(isnan(ultimo_perfil_valido))
                center_y = y_ref_local; % Se não tem histórico, usa o meio
            else
                % CORREÇÃO: Substituímos nanmean() por mean(..., 'omitnan')
                % nanmean precisa de toolbox extra, mean(..., 'omitnan') é padrão.
                center_y = mean(ultimo_perfil_valido, 'omitnan');
            end
            
            janela = 50; % Só olha +/- 50 pixels da posição anterior
            y_start = max(1, round(center_y - janela));
            y_end = min(h_roi, round(center_y + janela));
            
            for col = 1:w_roi
                % Busca restrita na janela vertical
                idx_rel = find(bw_edges(y_start:y_end, col), 1, 'first');
                if ~isempty(idx_rel)
                    perfil(col) = idx_rel + y_start - 1;
                end
            end
        end

        % ==========================================================
        % PARTE 3: PÓS-PROCESSAMENTO E ESTABILIZAÇÃO
        % ==========================================================
        
        % 1. Preenchimento de Falhas
        perfil = fillmissing(perfil, 'pchip');
        perfil = fillmissing(perfil, 'nearest');
        
        % 2. Filtro Temporal Forte (Anti-Flicker)
        if k > 1
             % Se estiver no modo transparente, suaviza mais (alpha menor)
             if modo_transparente
                 alpha_surf = 0.2; % Confia mais no histórico
             else
                 alpha_surf = 0.6; % Responde rápido
             end
             
             % Média Ponderada com o frame anterior
             perfil = alpha_surf * perfil + (1-alpha_surf) * perfil_anterior;
        end
        
        perfil_anterior = perfil;
        if ~all(isnan(perfil)), ultimo_perfil_valido = perfil; end
        
        % Suavização espacial final
        perfil = movmedian(perfil, 10);

        % ==========================================================
        % PARTE 4: CÁLCULOS FÍSICOS (CM, Amplitude...)
        % ==========================================================
        
        delta_h = y_ref_local - perfil;
        surface_profiles(k, :) = delta_h;

        if ~isnan(mid_col_frame) && mid_col_frame > 1 && mid_col_frame < w_roi
            left_signal_atual = delta_h(1:mid_col_frame);
            right_signal_atual = delta_h(mid_col_frame+1:end);
        else
            left_signal_atual = NaN; right_signal_atual = NaN;
        end
        
        altura_estatica_mm = 400; 
        altura_estatica_px = altura_estatica_mm / px_to_mm;

        if ~isnan(mid_col_frame)
            x_coords_px = (1:w_roi) - mid_col_frame;
            coluna_agua_px = max(0, altura_estatica_px + delta_h);
            
            valid = ~isnan(coluna_agua_px);
            if any(valid)
                momento = sum(x_coords_px(valid) .* coluna_agua_px(valid));
                area = sum(coluna_agua_px(valid));
                deslocamento_cm(k) = (momento / area) * px_to_mm;
            else
                deslocamento_cm(k) = NaN;
            end
        else
            deslocamento_cm(k) = NaN;
        end

        if ~all(isnan(delta_h))
            maior_amp_por_frame(k) = max(delta_h, [], 'omitnan');
            menor_amp_por_frame(k) = min(delta_h, [], 'omitnan');
        end
        if ~all(isnan(left_signal_atual))
            [~, idx] = max(abs(left_signal_atual)); 
            amp_left_time(k) = left_signal_atual(idx) * px_to_mm; 
        end
        if ~all(isnan(right_signal_atual))
            [~, idx] = max(abs(right_signal_atual)); 
            amp_right_time(k) = right_signal_atual(idx) * px_to_mm; 
        end

        % ==========================================================
        % PARTE 5: VISUALIZAÇÃO
        % ==========================================================
        
        imshow(roi_gray); hold on; 
        
        % Define a cor da linha e o texto do título
        if modo_transparente
            cor_linha = 'm'; % Magenta
            texto_modo = "Transparente";
        else
            cor_linha = 'r'; % Vermelho
            texto_modo = "Sólido";
        end
        
        plot(1:w_roi, perfil, cor_linha, 'LineWidth', 2);  
        yline(y_ref_local, 'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2); 
        xline(mid_col_frame, 'Color', [0 1 0], 'LineStyle', '--');  
        
        % Desenha pontos (Debug)
        if size(centroids, 1) == 2
             offset_y = y_dot_min - y_min;
             plot(centroids(:,1), centroids(:,2) + offset_y, 'mo', 'MarkerSize', 10, 'LineWidth', 2);
        end
        
        if ~isnan(deslocamento_cm(k))
            cm_plot = mid_col_frame + (deslocamento_cm(k) / px_to_mm);
            plot(cm_plot, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6); 
        end
        
        % Título corrigido (Sem usar função externa)
        title(sprintf('Frame %d | Modo: %s | Shift: %.1f', k, texto_modo, center_shift));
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

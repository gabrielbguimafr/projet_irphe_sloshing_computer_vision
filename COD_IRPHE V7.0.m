clear all; close all;

% =========================================================================
% CONFIGURAÇÕES INICIAIS
% =========================================================================

% ROI fixa
y_min = 990; y_max = 2000;
x_min = 435;  x_max = 1515;

w_roi = x_max - x_min + 1;
h_roi = y_max - y_min + 1;

% --- ROI SECUNDÁRIA (PONTOS DE RASTREAMENTO - AJUSTE FINO) ---
y_dot_min = 1848;  
y_dot_max = 1951; 
x_dot_min = x_min; 
x_dot_max = x_max;

% Linha de referência
nivel_agua_original = 1471;
y_ref_local = nivel_agua_original - y_min + 1;
y_ref_global = nivel_agua_original;

% Paths
freq = {'0900','0905', '0910', '0915', '0920', '0925', '0930', '0935', '0940', '0945', '0950', '0955', '0960', ...
    '0970', '0980', '0990', '1000', '1010'};
% freq = {'1000d'};

output_folder = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\imagens\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\dados_brutos\';

% Vetores de armazenamento final
media_maior_amp_mm_array = zeros(length(freq),1);
media_menor_amp_mm_array = zeros(length(freq),1);
media_altura_mm_array = zeros(length(freq),1);
media_deslocamento_cm_array = zeros(length(freq), 1);
fase_graus_array = zeros(length(freq), 1);
amplitude_total_cm_pct_array = zeros(length(freq), 1);

% Tempo de início e de fim dos vídeos
%         0900  0905 0910 0915 0920 0925 0930 0935 0940 0945 0950 0955 0960 0970 0980 0990 1000 1010   
t_inicio = [30,   30,  30,  20,  20,  20,  20,  20,  20,  20,  30,  20,  20,  10,  10,  10,  10,  10];
t_final  = [140, 140, 110,  90,  90,  95,  95,  95,  80,  80, 140, 100,  80,  60,  60,  65,  70,  65];

% Referência global do meio do tanque
ref_dots_x_global = 972; % Era 972 mas tentei fazer -3.2  que estava existindo quando fazia 1000d

for j= 1:length(freq)

    nom_video = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\064_"+freq(j)+".mp4"];
    video = VideoReader(nom_video);
    nFrames = floor((video.Duration * video.FrameRate));
    
    % --- 1. DEFINIÇÃO DA CONVERSÃO E JANELA ---
    px_to_mm = 0.437062937; 
    
    frame_inicial = max(1, round(t_inicio(j) * video.FrameRate));
    frame_final   = min(nFrames, round(t_final(j) * video.FrameRate));
    
    fprintf('Vídeo %s: Analisando de %.1fs a %.1fs\n', freq{j}, t_inicio(j), t_final(j));

    % --- 2. INICIALIZAÇÃO DE VETORES ---
    surface_profiles = NaN(nFrames, w_roi);
    amp_left_time = NaN(nFrames, 1);
    amp_right_time = NaN(nFrames, 1);
    deslocamento_cm = NaN(nFrames, 1);
    posicao_tanque_time = NaN(nFrames, 1);
    maior_amp_por_frame = NaN(nFrames, 1);
    menor_amp_por_frame = NaN(nFrames, 1);

    % Variáveis de estado
    posicao_anterior_tanque = 0; 
    perfil_anterior = NaN(1, w_roi);
    last_cx_L = NaN; 
    last_cx_R = NaN;
    jump_threshold_temporal = 300;
    
    % Flag para forçar o primeiro shift (Destrava o gráfico)
    primeiro_shift_detectado = false; 

    for k = frame_inicial:frame_final
        frame = read(video, k);
        gray = frame(:, :, 1); 

        % ==========================================================
        % PARTE 1: RASTREAMENTO DO TANQUE (CORRIGIDO PARA CORTES)
        % ==========================================================
        roi_dots = gray(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
        [h_d, w_d] = size(roi_dots);
        half_w = floor(w_d / 2);
        
        roi_L = roi_dots(:, 1:half_w);
        roi_R = roi_dots(:, half_w+1:end);
        
        tol_escuro = 60; 
        
        % -- Esquerda --
        min_L = double(min(roi_L(:)));
        bin_L = roi_L < (min_L + tol_escuro);
        bin_L = imclearborder(bwareaopen(bin_L, 10));
        props_L = regionprops(bin_L, 'Centroid', 'Area', 'Eccentricity');
        idx_valid_L = find([props_L.Area] > 20 & [props_L.Area] < 600 & [props_L.Eccentricity] < 0.9);
        
        if ~isempty(idx_valid_L)
            [~, idx_max] = max([props_L(idx_valid_L).Area]);
            centroid_L = props_L(idx_valid_L(idx_max)).Centroid;
            last_cx_L = centroid_L(1); % Atualiza memória X
        end
        
        % -- Direita --
        min_R = double(min(roi_R(:)));
        bin_R = roi_R < (min_R + tol_escuro);
        bin_R = imclearborder(bwareaopen(bin_R, 10));
        props_R = regionprops(bin_R, 'Centroid', 'Area', 'Eccentricity');
        idx_valid_R = find([props_R.Area] > 20 & [props_R.Area] < 600 & [props_R.Eccentricity] < 0.9);
        
        if ~isempty(idx_valid_R)
            [~, idx_max] = max([props_R(idx_valid_R).Area]);
            c_temp = props_R(idx_valid_R(idx_max)).Centroid;
            centroid_R = [c_temp(1) + half_w, c_temp(2)];
            last_cx_R = centroid_R(1); % Atualiza memória X
        end
        
        % --- CÁLCULO DO SHIFT (A Correção do Travamento) ---
        center_shift = posicao_anterior_tanque;
        
        if ~isnan(last_cx_L) && ~isnan(last_cx_R)
            current_avg_x = (last_cx_L + last_cx_R) / 2;
            % Converte a posição local (ROI) para Global somando o inicio da ROI (x_min)
            posicao_global_atual = current_avg_x + x_min - 1; 
            
            % Agora comparamos Global com Global
            raw_shift = posicao_global_atual - ref_dots_x_global; 
            
            % LÓGICA DESTRAVADA:
            % Se for a primeira vez que detectamos os pontos (logo após o corte),
            % ACEITAMOS o valor imediatamente, ignorando o filtro < 20.
            if ~primeiro_shift_detectado
                center_shift = raw_shift; % Teletransporte para a posição real
                primeiro_shift_detectado = true;
            else
                % Depois do primeiro frame, usamos o filtro suave
                if abs(raw_shift - posicao_anterior_tanque) < 20
                    alpha = 0.3; 
                    center_shift = alpha * raw_shift + (1-alpha) * posicao_anterior_tanque;
                else
                    % Se o salto for muito grande no meio do vídeo, mantém o anterior (ruído)
                    center_shift = posicao_anterior_tanque;
                end
            end
        end

        posicao_anterior_tanque = center_shift;
        posicao_tanque_time(k) = center_shift;
        
        % Linha Verde: Agora ela deve se mover desde o primeiro frame analisado
        mid_col_frame = round((w_roi / 2) + center_shift);

        % ==========================================================
        % PARTE 2: DETECÇÃO DO PERFIL (V5.6)
        % ==========================================================
        roi_gray = gray(y_min:y_max, x_min:x_max);
        roi = roi_gray;
        
        roi_filtered = imgaussfilt(roi_gray, 2);
        bw_edges = edge(roi_filtered, 'Canny', [0.02 0.1]);
        bw_dilated = imdilate(bw_edges, strel('line', 5, 0)); 
        bw = bwareaopen(bw_dilated, 50);
        
        perfil = NaN(1, w_roi);
        for col = 1:w_roi
            idx = find(bw(:, col), 1, 'first');
            if ~isempty(idx), perfil(col) = idx; end
        end

        % ==========================================================
        % PARTE 3: FILTRAGEM
        % ==========================================================
        perfil = fillmissing(filloutliers(perfil, 'linear', 'movmedian', 30), 'pchip');
        perfil = movmedian(fillmissing(perfil, 'nearest'), 5);

        if k > frame_inicial
             if any(abs(perfil - perfil_anterior) > jump_threshold_temporal), perfil = perfil_anterior; end
        end
        perfil_anterior = perfil;

        % ==========================================================
        % PARTE 4: CÁLCULOS FÍSICOS (CM RELATIVO AO TANQUE)
        % ==========================================================
        delta_h = y_ref_local - perfil;
        surface_profiles(k, :) = delta_h;
        altura_estatica_px = 400 / px_to_mm;

        if ~isnan(mid_col_frame)
            % 1. Coordenadas X agora são relativas à LINHA VERDE (Tanque Móvel)
            x_coords_relative = (1:w_roi) - mid_col_frame; 
            
            coluna_agua_px = max(0, altura_estatica_px + delta_h);
            valid = ~isnan(coluna_agua_px);
            
            if any(valid)
                % 2. Momento calculado a partir do centro do tanque
                momento = sum(x_coords_relative(valid) .* coluna_agua_px(valid));
                area = sum(coluna_agua_px(valid));
                x_cm_relativo_px = momento / area;
                
                % 3. CM RELATIVO
                % É a distância entre o CM da água e o eixo Y ajustado.
                deslocamento_cm(k) = (x_cm_relativo_px) * px_to_mm;
            else
                deslocamento_cm(k) = NaN;
            end
        end

        % Amplitudes Esquerda/Direita (Relativas ao tanque móvel)
        if mid_col_frame > 1 && mid_col_frame < w_roi
            left_signal = delta_h(1:mid_col_frame);
            right_signal = delta_h(mid_col_frame+1:end);
            if any(~isnan(left_signal)), [~, idx] = max(abs(left_signal)); amp_left_time(k) = left_signal(idx) * px_to_mm; end
            if any(~isnan(right_signal)), [~, idx] = max(abs(right_signal)); amp_right_time(k) = right_signal(idx) * px_to_mm; end
        end
        
        if ~all(isnan(delta_h))
            maior_amp_por_frame(k) = max(delta_h, [], 'omitnan');
            menor_amp_por_frame(k) = min(delta_h, [], 'omitnan');
        end

        % ==========================================================
        % PARTE 5: VISUALIZAÇÃO
        % ==========================================================
        imshow(roi); hold on;
        plot(1:w_roi, perfil, 'r', 'LineWidth', 2);
        
        yline(y_ref_local, 'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2); 
        xline(mid_col_frame, 'Color', [0 1 0], 'LineStyle', '--', 'LineWidth', 1.5); % Verde segue o tanque 
        xline(w_roi/2, 'Color', [0.5 0.5 0.5], 'LineStyle', ':'); % Cinza é o zero da câmera

        % Desenha os pontos de rastreamento
        offset_y = y_dot_min - y_min;
        if exist('centroid_L', 'var') && ~isnan(centroid_L(1))
            plot(centroid_L(1), centroid_L(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
        end
        if exist('centroid_R', 'var') && ~isnan(centroid_R(1))
            plot(centroid_R(1), centroid_R(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
        end
        
        if ~isnan(deslocamento_cm(k))
            % Para plotar na tela (que é fixa), somamos o shift visualmente
            % Mas o dado salvo em 'deslocamento_cm' é o relativo
            cm_plot = mid_col_frame + (x_cm_relativo_px); 
            plot(cm_plot, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6); 
        end
        
        title(sprintf('Frame %d | Shift: %.1f', k, center_shift));
        drawnow; hold off;
    end
    
    % --- CÁLCULO AUTOMÁTICO DA FASE (CORRELAÇÃO) ---
   % Prepara os sinais: CM (Resposta) e Tanque (Excitação)
    % Remove NaNs e centraliza na média (Remove nível DC)
    valid_idx = ~isnan(posicao_tanque_time) & ~isnan(deslocamento_cm);
    x_tank = posicao_tanque_time(valid_idx) * px_to_mm;
    y_cm   = deslocamento_cm(valid_idx);
    
    if length(x_tank) > 100
        x_tank = x_tank - mean(x_tank);
        y_cm   = y_cm - mean(y_cm);
        
        % Correlação cruzada: Procura o atraso em até 1.5 segundos
        % (Janela maior ajuda nas frequências baixas 0.900 Hz)
        max_lag = round(1.5 * video.FrameRate); 
        [c, lags] = xcorr(y_cm, x_tank, max_lag, 'coeff');
        
        [~, max_idx] = max(c);
        lag_frames = lags(max_idx); % Se positivo, Y está "atrasado" em relação a X
        
        % Conversão para Graus
        % O Paper usa convenção: Atraso = Fase Negativa (0 -> -90 -> -180)
        freq_hz = str2double(freq{j}) / 1000;
        periodo_frames = video.FrameRate / freq_hz;
        
        fase_calc = -(lag_frames / periodo_frames) * 360; % <--- SINAL NEGATIVO AQUI
        
        % Ajuste matemático para manter a curva suave entre +20 e -200
        % Evita saltos bruscos de 180 graus
        fase_graus_array(j) = mod(fase_calc + 180, 360) - 180;
        if fase_graus_array(j) > 20 % Se der positivo "falso", joga para trás
             fase_graus_array(j) = fase_graus_array(j) - 360;
        end
    else
        fase_graus_array(j) = NaN;
    end
    fprintf('Vídeo %s | Fase Calculada: %.1f graus\n', freq{j}, fase_graus_array(j));
    
    % --- CÁLCULO DA AMPLITUDE TOTAL DO CM (Pico a Pico em %) ---
    cm_limpo = deslocamento_cm(~isnan(deslocamento_cm));
    
    if length(cm_limpo) > 10
        % Encontra os picos positivos
        [pks, ~] = findpeaks(cm_limpo);
        if isempty(pks), pks = max(cm_limpo); end
        
        % Encontra os vales (picos negativos)
        [vls, ~] = findpeaks(-cm_limpo);
        if isempty(vls), vls = -min(cm_limpo); end
        
        % Média das alturas máximas e mínimas
        media_pico = mean(pks);
        media_vale = mean(vls); % Valor positivo da profundidade do vale
        
        % Amplitude Total = |Pico| + |Vale|
        amp_total_mm = media_pico + media_vale;
        
        % Cálculo da Porcentagem da Largura (500mm)
        largura_tanque_mm = 500;
        amplitude_total_cm_pct_array(j) = (amp_total_mm / largura_tanque_mm) * 100;
    else
        amplitude_total_cm_pct_array(j) = NaN;
    end
    
    fprintf('Vídeo %s: Amp. Total CM = %.2f mm (%.2f%%)\n', ...
        freq{j}, amp_total_mm, amplitude_total_cm_pct_array(j));

    % =====================================================================
    % PARTE FINAL: PLOTS E SALVAMENTO DE DADOS (Restaurado V5.6/V5.7)
    % =====================================================================
    
    % Conversão para milímetros
    maior_amp_mm = (maior_amp_por_frame * px_to_mm) ;
    menor_amp_mm = (menor_amp_por_frame * px_to_mm) ;

    % Médias
    media_maior_amp_mm_array(j) = mean(maior_amp_mm(~isnan(maior_amp_mm)));
    media_menor_amp_mm_array(j) = mean(menor_amp_mm(~isnan(menor_amp_mm)));
    media_deslocamento_cm_array(j) = mean(abs(deslocamento_cm(~isnan(deslocamento_cm))));
    media_altura_mm_array(j) = media_maior_amp_mm_array(j) - media_menor_amp_mm_array(j);

    % Prints no console
    fprintf('Vídeo %s Terminado.\n', freq{j});
    fprintf('Média da maior amplitude: %.2f mm\n', media_maior_amp_mm_array(j));
    fprintf('Média do deslocamento CM: %.2f mm\n', media_deslocamento_cm_array(j));

    % Tempo em segundos
    tempo = (1:nFrames) / video.FrameRate;

    % Dados das frequências
    save(fullfile(output_folder_dat, "dados_amplitudes_"+freq(j)+".dat"), 'media_maior_amp_mm_array', '-ascii');
    save(fullfile(output_folder_dat, "dados_amplitudes_"+freq(j)+".dat"), 'media_menor_amp_mm_array', '-ascii');
    
    % Correção zero para plot
    amp_left_time_corrigido = amp_left_time - mean(amp_left_time(~isnan(amp_left_time)));
    amp_right_time_corrigido = amp_right_time - mean(amp_right_time(~isnan(amp_right_time)));

    % --- F2: Amplitude com sinal AO REDOR DE ZERO ---
    f2 = figure('Visible', 'off');
    subplot(2,1,1);
    plot(tempo, amp_left_time_corrigido, 'b'); hold on;
    % plot(tempo, amp_left_time_corrigido, 'b.');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Esquerda'); grid on;

    subplot(2,1,2);
    plot(tempo, amp_right_time_corrigido, 'r'); hold on;
    % plot(tempo, amp_right_time_corrigido, 'r.');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Direita'); grid on;
    saveas(f2, fullfile(output_folder, ["amp_064_freq_"+freq(j)+"_picos.png"]));

    % --- F3: Séries temporais dos vales e dos picos ---
    f3 = figure('Visible', 'off');
    plot(tempo, maior_amp_mm, 'g'); hold on;
    plot(tempo, menor_amp_mm, 'm');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)');
    title(["Amplitude Max/Min Freq " + freq(j)]);
    legend('Superior', 'Inferior'); grid on;
    saveas(f3, fullfile(output_folder,["amp_064_freq_"+freq(j)+"_maior_menor.png"]));

    % --- F5: Oscilação Horizontal do CM ---
    f5 = figure('visible', 'off');
    plot(tempo, deslocamento_cm, 'b', 'LineWidth', 1); hold on;
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento CM (mm)');
    title('Oscilação do Centro de Massa'); grid on;
    saveas(f5, fullfile(output_folder,["movimento_cm_064_"+freq(j)+".png"]));
    % Salvar nos dados brutos
    data_com_tanque = [tempo', deslocamento_cm];
    save(fullfile(output_folder_dat, "dados_movimento_cm_"+freq(j)+".dat"), 'data_com_tanque', '-ascii');

    % --- ANÁLISE DO MOVIMENTO DO TANQUE (Restaurado do V5.7) ---
    posicao_tanque_mm = posicao_tanque_time * px_to_mm;
    posicao_tanque_mm_zero = posicao_tanque_mm - mean(posicao_tanque_mm(~isnan(posicao_tanque_mm)));

    p_tanque = figure('Visible', 'off');
    plot(tempo, posicao_tanque_mm_zero, 'k', 'LineWidth', 1.5);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo)); ylabel('Deslocamento (mm)');
    legend('Movimento do Tanque');
    title('Movimento do Tanque (Excitação)'); grid on;
    saveas(p_tanque, fullfile(output_folder, ["movimento_tanque_064_"+freq(j)+".png"]));

    % --- F8: CICLO DE HISTERESE (Fase) ---
    f8 = figure('Visible', 'off');
    plot(posicao_tanque_mm_zero, deslocamento_cm, 'b', 'LineWidth', 1.5);
    xlabel('Posição do Tanque (mm)');
    ylabel('Posição do CM (mm)');
    title(['Ciclo de Histerese (Fase) - Freq: ' freq{j}]);
    grid on; axis equal;
    saveas(f8, fullfile(output_folder, ["fase_ciclo_064_"+freq(j)+".png"]));
    
    close all
    clear maior_amp_mm menor_amp_mm amp_left_time amp_right_time surface_profiles
end

% =========================================================================
% PLOTS FINAIS COMPARATIVOS (FORA DO LOOP)
% =========================================================================

% Definição numérica das frequências para o eixo X
freq_num = [0.900, 0.905, 0.910, 0.915, 0.920, 0.925, 0.930, 0.935, 0.940, 0.945, 0.950, 0.955, 0.960, 0.970, 0.980, 0.990, 1.000, 1.010];

% --- F4: Comparação das Médias ---
f4 = figure('Visible', 'on');
hold on;
plot(freq_num, media_maior_amp_mm_array, 'g-o', 'LineWidth', 2);
plot(freq_num, -media_menor_amp_mm_array, 'm-s', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Amplitude média (mm)');
title('Comparação das Médias das Maiores e Menores Amplitudes');
legend('Maior amplitude média', 'Menor amplitude média');
grid on;
saveas(f4, fullfile(output_folder, ["amplitudes_064_grafico_das_frequencias.png"]));

% --- F6: Deslocamento médio do CM ---
f6 = figure('Visible', 'on');
plot(freq_num, media_deslocamento_cm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Deslocamento médio absoluto do CM (mm)');
title('Deslocamento Médio do Centro de Massa por Frequência');
grid on;
saveas(f6, fullfile(output_folder, ["amplitudes_064_media_deslocamento_cm.png"]));

% --- F7: Altura média ---
f7 = figure('Visible', 'on');
plot(freq_num, media_altura_mm_array, 'b-o', 'LineWidth', 2);
xlabel('Frequência (Hz)');
ylabel('Altura média(mm)');
title('Altura média pela frequência');
grid on;
saveas(f7, fullfile(output_folder, ["amplitudes_064_media_das_alturas.png"]));

% --- F9: DIAGRAMA DE FASE (BODE) ---
f9 = figure('Visible', 'on'); 
% Plota os pontos com linha vermelha conectada
plot(freq_num, fase_graus_array, 'r-o', 'LineWidth', 1.5, 'MarkerFaceColor', 'r', 'MarkerSize', 4);
hold on;
yline(0, 'k--', 'Linear (0\circ)', 'LabelHorizontalAlignment', 'left');
yline(-90, 'k--', 'Ressonância (-90\circ)', 'LabelHorizontalAlignment', 'left');
yline(-180, 'k--', 'Oposição (-180\circ)', 'LabelHorizontalAlignment', 'left');
xlabel('Frequência (Hz)');
ylabel('Defasagem (Graus)');
title('Diagrama de Fase: Atraso do CM em relação ao Tanque');
grid on;
ylim([-200 20]); % Fixa o eixo Y para ficar igual ao do artigo
xlim([min(freq_num) max(freq_num)]);

saveas(f9, fullfile(output_folder, ["diagrama_fase_bode.png"]));

% --- F10: AMPLITUDE TOTAL DO CM EM PORCENTAGEM (Pico a Pico) ---
f10 = figure('Visible', 'on');
plot(freq_num, amplitude_total_cm_pct_array, 'bo', 'LineWidth', 2, 'MarkerFaceColor', 'b');
xlabel('Frequência (Hz)');
ylabel('Amplitude Total (% da Largura)');
title('Amplitude Total de Oscilação do CM (Pico a Pico)');
grid on;
saveas(f10, fullfile(output_folder, ["amplitudes_064_cm_total_percent.png"]));

% Salva os dados em arquivo
data_cm_pct = [freq_num', amplitude_total_cm_pct_array];
save(fullfile(output_folder_dat, "dados_cm_total_percent.dat"), 'data_cm_pct', '-ascii');

% Saves finais
data_media_deslocamento_cm = [freq_num', media_deslocamento_cm_array];
data_media_altura = [freq_num', media_altura_mm_array];
data_media_maior_menor = [freq_num', media_maior_amp_mm_array, media_menor_amp_mm_array];

save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento_cm', '-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"), 'data_media_maior_menor', '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"), 'data_media_altura', '-ascii');
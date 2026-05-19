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

output_folder = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\imagens\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\dados_brutos\';

% Vetores de armazenamento final
media_maior_amp_mm_array = zeros(length(freq),1);
media_menor_amp_mm_array = zeros(length(freq),1);
media_altura_mm_array = zeros(length(freq),1);
media_deslocamento_cm_array = zeros(length(freq), 1);

for j= 1:length(freq)

    nom_video = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\064_"+freq(j)+".mp4"];
    video = VideoReader(nom_video);
    nFrames = floor((video.Duration * video.FrameRate));

    % Inicializações dos vetores temporais
    surface_profiles = NaN(nFrames, w_roi);
    amp_left_time = NaN(nFrames, 1);
    amp_right_time = NaN(nFrames, 1);
    deslocamento_cm = NaN(nFrames, 1);
    posicao_tanque_time = NaN(nFrames, 1);
    maior_amp_por_frame = NaN(nFrames, 1);
    menor_amp_por_frame = NaN(nFrames, 1);

    px_to_mm = 0.437062937; 
    
    % --- VARIÁVEIS DE ESTADO (MISTURA V5.6 e V5.7) ---
    
    % Para os PONTOS (V5.7)
    ref_dots_x = NaN; 
    posicao_anterior_tanque = 0; 
    last_cx_L = NaN; 
    last_cx_R = NaN;
    
    % Para o PERFIL (V5.6)
    perfil_anterior = NaN(1, w_roi);
    jump_threshold_temporal = 300; 

    for k = 1:nFrames
        frame = read(video, k);
        gray = frame(:, :, 1); 

        % ==========================================================
        % PARTE 1: RASTREAMENTO DO TANQUE (Lógica V5.7 - Blindada)
        % ==========================================================
        
        roi_dots = gray(y_dot_min:y_dot_max, x_dot_min:x_dot_max);
        [h_d, w_d] = size(roi_dots);
        half_w = floor(w_d / 2);
        
        roi_L = roi_dots(:, 1:half_w);
        roi_R = roi_dots(:, half_w+1:end);
        
        tol_escuro = 30; % Tolerancia adaptativa
        
        % -- Esquerda --
        min_L = double(min(roi_L(:)));
        bin_L = roi_L < (min_L + tol_escuro);
        bin_L = bwareaopen(bin_L, 10);
        bin_L = imclearborder(bin_L);
        props_L = regionprops(bin_L, 'Centroid', 'Area', 'Eccentricity');
        idx_valid_L = find([props_L.Area] > 20 & [props_L.Area] < 600 & [props_L.Eccentricity] < 0.9);
        
        centroid_L = [NaN, NaN];
        if ~isempty(idx_valid_L)
            [~, idx_max] = max([props_L(idx_valid_L).Area]);
            centroid_L = props_L(idx_valid_L(idx_max)).Centroid;
            last_cx_L = centroid_L(1);
        end
        
        % -- Direita --
        min_R = double(min(roi_R(:)));
        bin_R = roi_R < (min_R + tol_escuro);
        bin_R = bwareaopen(bin_R, 10);
        bin_R = imclearborder(bin_R);
        props_R = regionprops(bin_R, 'Centroid', 'Area', 'Eccentricity');
        idx_valid_R = find([props_R.Area] > 20 & [props_R.Area] < 600 & [props_R.Eccentricity] < 0.9);
        
        centroid_R = [NaN, NaN];
        if ~isempty(idx_valid_R)
            [~, idx_max] = max([props_R(idx_valid_R).Area]);
            c_temp = props_R(idx_valid_R(idx_max)).Centroid;
            centroid_R = [c_temp(1) + half_w, c_temp(2)];
            last_cx_R = centroid_R(1);
        end
        
        % Cálculo do Shift (Centro do Tanque)
        center_shift = posicao_anterior_tanque;
        if ~isnan(last_cx_L) && ~isnan(last_cx_R)
            current_avg_x = (last_cx_L + last_cx_R) / 2;
            if isnan(ref_dots_x), ref_dots_x = current_avg_x; end
            
            raw_shift = current_avg_x - ref_dots_x;
            if abs(raw_shift - posicao_anterior_tanque) < 20
                alpha = 0.3; 
                center_shift = alpha * raw_shift + (1-alpha) * posicao_anterior_tanque;
            end
        end
        posicao_anterior_tanque = center_shift;
        posicao_tanque_time(k) = center_shift;
        mid_col_frame = round((w_roi / 2) + center_shift);

        % ==========================================================
        % PARTE 2: DETECÇÃO DO PERFIL (Lógica V5.6 - A Original)
        % ==========================================================
        
        roi_gray = gray(y_min:y_max, x_min:x_max);
        roi = roi_gray; % Compatibilidade com plot
        
        % 1. Suavização
        roi_filtered = imgaussfilt(roi_gray, 2);
        
        % 2. Canny (O original que funcionava)
        bw_edges = edge(roi_filtered, 'Canny', [0.02 0.1]);
        
        % 3. O SEGREDO DO V5.6: Dilatação Horizontal
        % Isso conecta a água e ignora paredes verticais
        se_horiz = strel('line', 5, 0); 
        bw_dilated = imdilate(bw_edges, se_horiz); 
        bw = bwareaopen(bw_dilated, 50);
        
        perfil = NaN(1, w_roi);
        for col = 1:w_roi
            idx = find(bw(:, col), 1, 'first');
            if ~isempty(idx)
                perfil(col) = idx;
            end
        end

        % ==========================================================
        % PARTE 3: FILTRAGEM (Lógica V5.6)
        % ==========================================================
        
        % Remove outliers
        perfil = filloutliers(perfil, 'linear', 'movmedian', 30);
        perfil = fillmissing(perfil, 'pchip');
        perfil = fillmissing(perfil, 'nearest');
        
        % Suavização espacial
        perfil = movmedian(perfil, 5);

        % Filtro de Salto (Jump Threshold)
        jump_threshold = 200;
        for i = 2:length(perfil)
            if abs(perfil(i) - perfil(i-1)) > jump_threshold
                perfil(i) = perfil(i-1);
            end
        end
        
        % Filtro Temporal (Anti-Flicker)
        if k > 1
            delta_perfil = abs(perfil - perfil_anterior);
            if any(delta_perfil(~isnan(delta_perfil)) > jump_threshold_temporal)
                % Se variou demais, mantém o anterior (segurança)
                perfil = perfil_anterior; 
            else
                perfil_anterior = perfil;
            end
        else
            perfil_anterior = perfil;
        end

        % ==========================================================
        % PARTE 4: CÁLCULOS FÍSICOS
        % ==========================================================
        
        delta_h = y_ref_local - perfil;
        surface_profiles(k, :) = delta_h;

        % Centro de Massa (Integração)
        altura_estatica_mm = 400; 
        altura_estatica_px = altura_estatica_mm / px_to_mm;

        if ~isnan(mid_col_frame)
            % Usa o centro encontrado pelos PONTOS (Parte 1)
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

        % Amplitudes Esquerda/Direita
        if mid_col_frame > 1 && mid_col_frame < w_roi
            left_signal = delta_h(1:mid_col_frame);
            right_signal = delta_h(mid_col_frame+1:end);
            
            if any(~isnan(left_signal))
               [~, idx] = max(abs(left_signal));
               amp_left_time(k) = left_signal(idx) * px_to_mm;
            end
            if any(~isnan(right_signal))
               [~, idx] = max(abs(right_signal));
               amp_right_time(k) = right_signal(idx) * px_to_mm;
            end
        end
        
        % Máximos e Mínimos Globais
        if ~all(isnan(delta_h))
            maior_amp_por_frame(k) = max(delta_h, [], 'omitnan');
            menor_amp_por_frame(k) = min(delta_h, [], 'omitnan');
        end

        % ==========================================================
        % PARTE 5: VISUALIZAÇÃO EM TEMPO REAL
        % ==========================================================
        
        imshow(roi); hold on;
        
        % Perfil em Vermelho
        plot(1:w_roi, perfil, 'r', 'LineWidth', 2);
        
        % Linhas de referência
        yline(y_ref_local, 'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2); 
        xline(mid_col_frame, 'Color', [0 1 0], 'LineStyle', '--');  
        
        % Pontos de Rastreamento (Debug visual)
        offset_y = y_dot_min - y_min;
        if ~isnan(centroid_L(1))
            plot(centroid_L(1), centroid_L(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
        end
        if ~isnan(centroid_R(1))
            plot(centroid_R(1), centroid_R(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
        end
        
        % Centro de Massa
        if ~isnan(deslocamento_cm(k))
            cm_plot = mid_col_frame + (deslocamento_cm(k) / px_to_mm);
            plot(cm_plot, y_ref_local, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6); 
        end
        
        title(sprintf('Frame %d | Shift: %.1f', k, center_shift));
        drawnow; hold off;
    end

    % =====================================================================
    % PARTE FINAL: PLOTS E SALVAMENTO DE DADOS (Restaurado V5.6/V5.7)
    % =====================================================================
    
    % Conversão para milímetros
    maior_amp_mm = (maior_amp_por_frame * px_to_mm) ;
    menor_amp_mm = (menor_amp_por_frame * px_to_mm) ;

    % Médias
    media_maior_amp_mm_array(j) = mean(maior_amp_mm(~isnan(maior_amp_mm)));
    media_menor_amp_mm_array(j) = mean(menor_amp_mm(~isnan(menor_amp_mm)));
    media_deslocamento_cm_array(j) = mean(deslocamento_cm(~isnan(deslocamento_cm)));
    media_altura_mm_array(j) = media_maior_amp_mm_array(j) - media_menor_amp_mm_array(j);
    
    % Prints no console
    fprintf('Vídeo %s Terminado.\n', freq{j});
    fprintf('Média da maior amplitude: %.2f mm\n', media_maior_amp_mm_array(j));
    fprintf('Média do deslocamento CM: %.2f mm\n', media_deslocamento_cm_array(j));

    % Tempo em segundos
    tempo = (1:nFrames) / video.FrameRate;
    
    % Correção zero para plot
    amp_left_time_corrigido = amp_left_time - mean(amp_left_time(~isnan(amp_left_time)));
    amp_right_time_corrigido = amp_right_time - mean(amp_right_time(~isnan(amp_right_time)));

    % --- F2: Amplitude com sinal AO REDOR DE ZERO ---
    f2 = figure('Visible', 'off');
    subplot(2,1,1);
    plot(tempo, amp_left_time_corrigido, 'b'); hold on;
    plot(tempo, amp_left_time_corrigido, 'b.');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Esquerda'); grid on;

    subplot(2,1,2);
    plot(tempo, amp_right_time_corrigido, 'r'); hold on;
    plot(tempo, amp_right_time_corrigido, 'r.');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Direita'); grid on;
    saveas(f2, fullfile(output_folder, ["amp_064_freq_"+freq(j)+"_picos.png"]));

    % --- F3: Séries temporais dos vales e dos picos ---
    f3 = figure('Visible', 'on');
    plot(tempo, maior_amp_mm, 'g'); hold on;
    plot(tempo, menor_amp_mm, 'm');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)');
    title(["Amplitude Max/Min Freq " + freq(j)]);
    legend('Superior', 'Inferior'); grid on;
    saveas(f3, fullfile(output_folder,["amp_064_freq_"+freq(j)+"_maior_menor.png"]));

    % --- F5: Oscilação Horizontal do CM ---
    f5 = figure('visible', 'off');
    plot(tempo, deslocamento_cm, 'k');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento CM (mm)');
    title('Oscilação Horizontal do Centro de Massa'); grid on;
    saveas(f5, fullfile(output_folder,["amp_064_freq_"+freq(j)+"_deslocamento_CM.png"]));

    % --- ANÁLISE DO MOVIMENTO DO TANQUE (Restaurado do V5.7) ---
    posicao_tanque_mm = posicao_tanque_time * px_to_mm;
    posicao_tanque_mm_zero = posicao_tanque_mm - mean(posicao_tanque_mm(~isnan(posicao_tanque_mm)));

    % Gráfico Comparativo: Tanque vs Onda
    f_tanque = figure('Visible', 'off');
    plot(tempo, deslocamento_cm, 'b', 'LineWidth', 1); hold on;
    % Se quiser ver o tanque junto, descomente:
    % plot(tempo, posicao_tanque_mm_zero, 'k--', 'LineWidth', 1.5); 
    xlabel('Tempo (s)'); ylabel('Deslocamento (mm)');
    legend('Centro de Massa do Fluido');
    title('Movimento do CM'); grid on;
    saveas(f_tanque, fullfile(output_folder, ["movimento_cm_064_"+freq(j)+".png"]));

    p_tanque = figure('Visible', 'on');
    plot(tempo, posicao_tanque_mm_zero, 'k', 'LineWidth', 1.5);
    xlabel('Tempo (s)'); ylabel('Deslocamento (mm)');
    legend('Movimento do Tanque');
    title('Movimento do Tanque (Excitação)'); grid on;
    saveas(p_tanque, fullfile(output_folder, ["movimento_tanque_064_"+freq(j)+".png"]));

    % Salvar nos dados brutos
    data_com_tanque = [tempo', deslocamento_cm, posicao_tanque_mm_zero];
    save(fullfile(output_folder_dat, "dados_movimento_cm"+freq(j)+".dat"), 'data_com_tanque', '-ascii');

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
plot(freq_num, media_menor_amp_mm_array, 'm-s', 'LineWidth', 2);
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
ylabel('Deslocamento médio do CM (mm)');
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

% Saves finais
data_media_deslocamento_cm = [freq_num', media_deslocamento_cm_array];
data_media_altura = [freq_num', media_altura_mm_array];
data_media_maior_menor = [freq_num', media_maior_amp_mm_array, media_menor_amp_mm_array];

save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento_cm', '-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"), 'data_media_maior_menor', '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"), 'data_media_altura', '-ascii');
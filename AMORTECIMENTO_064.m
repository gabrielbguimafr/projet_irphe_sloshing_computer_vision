% =========================================================================
% AMORTECIMENTO_064.m
% Determina o coeficiente de amortecimento viscoso δ₁ pelo ajuste de
% um envelope exponencial ao decaimento livre do CM após desligar o motor.
%
% Método: Bäuerlein & Avila (2021), Seção 3.3
%   X(t) = C · exp(-δ₁·t) · cos(ω₁·t + φ₀)
%   Envelope: ±C · exp(-δ₁·t)
%   Linearização: ln(A_i) = ln(C) - δ₁·t_i  →  regressão linear
%
% Autor: Gabriel — Abril 2025
% =========================================================================

clear all; close all;

% =========================================================================
% BLOCO 0 — PARÂMETROS
% =========================================================================

% --- Caminhos dos arquivos de dados ---
pasta_dados  = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1150\dados_brutos\';
pasta_saida  = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1150\imagens\';
sufixo_video = '1040d';   % <-- altere para o vídeo desejado

arquivo_cm     = fullfile(pasta_dados, ['dados_movimento_cm_'     sufixo_video '.dat']);
arquivo_tanque = fullfile(pasta_dados, ['dados_movimento_tanque_' sufixo_video '.dat']);

% --- Geometria física ---
w_tanque_mm = 500;    % largura do tanque (mm)
h_agua_mm   = 115;    % altura da água em repouso (mm)

% --- Parâmetros do ajuste ---
% Instante em que o motor é desligado (s).
% Detectado automaticamente abaixo; ajuste manualmente se necessário.
t_desliga_manual = NaN;   % NaN = detecta automático | ex: 20.0 = usa fixo

% Janela de transiente a ignorar após o desligamento (s).
% Os primeiros segundos podem ter onda quebrando antes de virar onda plana.
t_transiente = 2.0;

% Proeminência mínima dos picos (mm) — evita detectar ruído como pico
min_prom_mm = 0.3;

% Frequência de amostragem do vídeo (Hz)
fs_video = 30;

% =========================================================================
% BLOCO 1 — CARREGAMENTO DOS DADOS
% =========================================================================

dados_cm     = load(arquivo_cm);
dados_tanque = load(arquivo_tanque);

t_cm     = dados_cm(:, 1);     % tempo (s)
X_cm     = dados_cm(:, 2);     % deslocamento CM (mm)
t_tanque = dados_tanque(:, 1);
X_tanque = dados_tanque(:, 1); % deslocamento do tanque (mm)

% =========================================================================
% BLOCO 2 — DETECÇÃO AUTOMÁTICA DO INSTANTE DE DESLIGAMENTO
% =========================================================================

if ~isnan(t_desliga_manual)
    t_desliga = t_desliga_manual;
    fprintf('Desligamento: t = %.2f s  [manual]\n', t_desliga);
else
    % Detecta quando a amplitude do tanque cai abaixo de 10% do máximo
    amp_tanque = abs(X_tanque);
    limiar     = 0.10 * max(amp_tanque);

    % Janela deslizante de 1 s: encontra onde a amplitude média cai
    janela_pts = round(fs_video * 1.0);
    amp_media  = movmean(amp_tanque, janela_pts);
    idx_para   = find(amp_media < limiar, 1, 'first');

    if isempty(idx_para)
        error('Não foi possível detectar o desligamento automaticamente. Defina t_desliga_manual.');
    end

    t_desliga = t_tanque(idx_para);
    fprintf('Desligamento detectado automaticamente: t = %.2f s\n', t_desliga);
end

% =========================================================================
% BLOCO 3 — RECORTE DA PARTE DE DECAIMENTO
% =========================================================================

mask_decay = t_cm >= t_desliga;
t_decay    = t_cm(mask_decay) - t_desliga;   % redefine t=0 no desligamento
X_decay    = X_cm(mask_decay);

fprintf('Pontos de decaimento disponíveis: %d  (%.1f s)\n', ...
    length(t_decay), max(t_decay));

% =========================================================================
% BLOCO 4 — DETECÇÃO DO ENVELOPE (picos e vales)
% =========================================================================

% Suavização leve antes de detectar picos (janela de ~0.1 s)
X_smooth = movmean(X_decay, round(fs_video * 0.1));

% Picos positivos
[pks_pos, locs_pos] = findpeaks( X_smooth, 'MinPeakProminence', min_prom_mm);
t_pks_pos = t_decay(locs_pos);

% Vales (inverte sinal para tratar como picos)
[pks_neg, locs_neg] = findpeaks(-X_smooth, 'MinPeakProminence', min_prom_mm);
t_pks_neg = t_decay(locs_neg);

% Combina picos e vales (todos positivos)
t_env = [t_pks_pos(:); t_pks_neg(:)];
A_env = [pks_pos(:);   pks_neg(:)];

% Ordena por tempo
[t_env, idx_ord] = sort(t_env);
A_env = A_env(idx_ord);

fprintf('Picos positivos detectados: %d\n', length(t_pks_pos));
fprintf('Vales negativos detectados: %d\n', length(t_pks_neg));

% =========================================================================
% BLOCO 5 — REGRESSÃO LINEAR (ajuste exponencial)
%
% X(t) = C · exp(-δ₁·t)
% ln(A) = ln(C) - δ₁·t   →   y = a + b·t  com b = -δ₁
% =========================================================================

% Ignora o transiente inicial (onda ainda não é plana)
mask_fit = t_env > t_transiente;
t_fit    = t_env(mask_fit);
A_fit    = A_env(mask_fit);

if length(t_fit) < 5
    error('Poucos pontos para o ajuste (n=%d). Reduza t_transiente ou min_prom_mm.', length(t_fit));
end

% Regressão linear em escala logarítmica
ln_A = log(A_fit);
p    = polyfit(t_fit, ln_A, 1);

delta1   = -p(1);        % taxa de amortecimento (s⁻¹)
C_mm     =  exp(p(2));   % amplitude inicial (mm)

% --- Frequência natural (relação de dispersão) ---
g      = 9.81;
w_m    = w_tanque_mm / 1000;
h_m    = h_agua_mm   / 1000;
omega1 = sqrt(g * (pi/w_m) * tanh(pi * h_m / w_m));   % rad/s
f1_hz  = omega1 / (2*pi);

% --- Grandezas adimensionais ---
C_norm  = C_mm / w_tanque_mm;     % C/w
gamma1  = delta1 / omega1;        % γ₁ = δ₁/ω₁

% --- Qualidade do ajuste: R² ---
ln_A_pred = polyval(p, t_fit);
SS_res    = sum((ln_A - ln_A_pred).^2);
SS_tot    = sum((ln_A - mean(ln_A)).^2);
R2        = 1 - SS_res / SS_tot;

% =========================================================================
% BLOCO 6 — RELATÓRIO NO CONSOLE
% =========================================================================

fprintf('\n========================================\n');
fprintf('  RESULTADO — Amortecimento viscoso\n');
fprintf('========================================\n');
fprintf('  C       = %8.3f mm   =  %.4f·w\n',   C_mm,   C_norm);
fprintf('  δ₁      = %8.4f s⁻¹\n',               delta1);
fprintf('  ω₁      = %8.4f rad/s  (f₁ = %.4f Hz)\n', omega1, f1_hz);
fprintf('  γ₁=δ₁/ω₁= %8.5f  (adimensional)\n',    gamma1);
fprintf('  R²      = %8.4f  (qualidade do ajuste)\n', R2);
fprintf('  [Artigo: δ₁≈0.065 s⁻¹, γ₁≈8.4×10⁻³]\n');
fprintf('========================================\n\n');

% =========================================================================
% BLOCO 7 — GRÁFICOS
% =========================================================================

T_periodo = 2*pi / omega1;   % período natural (s)

% --- Figura 1: decaimento completo com envelope ajustado ---
t_curva    = linspace(0, max(t_decay), 1000);
env_curva  = C_mm * exp(-delta1 * t_curva);

fig1 = figure('Name', 'Decaimento do CM', 'Position', [100 100 900 420]);
plot(t_decay / T_periodo, X_decay, 'Color', [0.2 0.45 0.8], 'LineWidth', 0.8);
hold on;
plot(t_curva / T_periodo,  env_curva, 'r-', 'LineWidth', 2.0);
plot(t_curva / T_periodo, -env_curva, 'r-', 'LineWidth', 2.0);
xline(0, 'k--', 'LineWidth', 1);
yline(0, 'k:',  'LineWidth', 0.8);
xlabel('Tempo  t/T');
ylabel('X_{CM}  (mm)');
title(sprintf('Decaimento do CM  |  \\delta_1 = %.4f s^{-1}  |  \\gamma_1 = %.5f', ...
    delta1, gamma1));
legend('Dados', sprintf('\\pm%.2f·e^{-%.4f·t}', C_mm, delta1), ...
    'Location', 'northeast', 'FontSize', 10);
grid on;
saveas(fig1, fullfile(pasta_saida, ['amortecimento_cm_' sufixo_video '.png']));

% --- Figura 2: ajuste linear em escala log (diagnóstico) ---
fig2 = figure('Name', 'Ajuste log-linear', 'Position', [100 550 600 350]);
semilogy(t_env, A_env, 'o', 'Color', [0.5 0.5 0.5], 'MarkerSize', 4); hold on;
semilogy(t_fit, A_fit, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 5);
semilogy(t_curva, C_mm * exp(-delta1 * t_curva), 'r-', 'LineWidth', 2);
xlabel('Tempo após desligamento (s)');
ylabel('Amplitude do pico (mm)  [escala log]');
title(sprintf('Regressão log-linear  |  R² = %.4f', R2));
legend('Excluídos (transiente)', 'Usados no ajuste', ...
    sprintf('%.3f·e^{-%.4f t}', C_mm, delta1), 'Location', 'northeast');
grid on;
saveas(fig2, fullfile(pasta_saida, ['ajuste_log_' sufixo_video '.png']));

% --- Figura 3: movimento do tanque (referência do corte) ---
fig3 = figure('Name', 'Movimento do tanque', 'Position', [750 100 600 300]);
plot(t_tanque, X_tanque, 'k', 'LineWidth', 1);
xline(t_desliga, 'r--', 'LineWidth', 1.5, 'Label', sprintf('t_{off}=%.1fs', t_desliga));
xlabel('Tempo (s)'); ylabel('Deslocamento (mm)');
title('Movimento do tanque — confirmação do desligamento');
grid on;
saveas(fig3, fullfile(pasta_saida, ['tanque_corte_' sufixo_video '.png']));

fprintf('Figuras salvas em: %s\n', pasta_saida);

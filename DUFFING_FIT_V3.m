% =========================================================================
% DUFFING_FIT.m
% Ajuste do oscilador de Duffing à curva de resposta experimental do CM.
% Bäuerlein & Avila (2021) — Seção 4, eqs. 4.5–4.9.
%
% Modelo adimensional (eq. 4.9):
%   X'' + 2γ₁X' + X + ε·X³ = c₁·A·Ω²·cos(Ωt)
%
% Solução por balanço harmônico: polinômio cúbico em u = X̂²:
%   (9/16)ε²u³ + (3/2)ε(1-Ω²)u² + [(1-Ω²)²+(2γ₁Ω)²]u - (c₁AΩ²)² = 0
%
% Notação:
%   ε — constante de não-linearidade ADIMENSIONAL (parâmetro ajustado)
%   ℓ — constante de não-linearidade DIMENSIONAL (m⁻²s⁻²)
%   Relação: ε = ℓ · w² / ω₁²
%
% Autor: Gabriel — Abril 2025
% =========================================================================

clear all; close all;

% =========================================================================
% BLOCO 0 — PARÂMETROS
% =========================================================================
pasta_dados = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1150\dados_brutos\';
pasta_saida = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1150\imagens\';

w_tanque_mm = 500;
h_agua_mm   = 115;
A_pct       = 0.64;
A           = A_pct / 100;

% delta1      = 0.0618;   % δ₁ (s⁻¹) do ensaio de decaimento
delta1      = 0.0529;   % δ₁ (s⁻¹) do ensaio de decaimento
eps_inicial = 1;
eps_min     = -500;
eps_max     =  80;

% =========================================================================
% BLOCO 1 — CONSTANTES
% =========================================================================
g      = 9.81;
w_m    = w_tanque_mm / 1000;
h_m    = h_agua_mm   / 1000;
omega1 = sqrt(g * (pi/w_m) * tanh(pi * h_m / w_m));
f1_hz  = omega1 / (2*pi);
gamma1 = delta1 / omega1;
c1     = (8/pi^3) * tanh(pi*h_m/w_m) / (h_m/w_m);

fprintf('ω₁ = %.4f rad/s | f₁ = %.4f Hz\n', omega1, f1_hz);
fprintf('δ₁ = %.4f s⁻¹  | γ₁ = δ₁/ω₁ = %.5f\n', delta1, gamma1);
fprintf('c₁ = %.4f\n\n', c1);

% =========================================================================
% BLOCO 2 — DADOS EXPERIMENTAIS
% dados_cm_total_percent.dat: [Ω, X̂ (%)] — semi-amplitude/w × 100
% =========================================================================
dados        = load(fullfile(pasta_dados, 'dados_cm_total_percent.dat'));
Omega_exp    = dados(:,1);
Xhat_exp_pct = dados(:,2);
Xhat_exp     = Xhat_exp_pct / 100;

fprintf('Dados: %d pts | Ω∈[%.3f,%.3f] | X̂_max=%.2f%%\n\n', ...
    length(Omega_exp), min(Omega_exp), max(Omega_exp), max(Xhat_exp_pct));

% =========================================================================
% BLOCO 3 — FUNÇÃO: ramos de Duffing via polinômio cúbico em u = X̂²
%
% Lógica de classificação dos ramos:
%   1. Calcula todas as raízes reais positivas para cada Ω.
%   2. Identifica a REGIÃO DE HISTERESE: intervalo de Ω onde existem
%      exatamente 3 raízes positivas reais.
%   3. Classifica os casos de 1 raiz por POSIÇÃO relativa à histerese:
%        • Ω à ESQUERDA da histerese → raiz única = ramo INFERIOR (r_inf)
%        • Ω à DIREITA da histerese  → raiz única = ramo SUPERIOR (r_sup)
%   Isso elimina a linha vertical espúria que aparecia quando o caso-1
%   era sempre atribuído ao ramo superior.
% =========================================================================


% =========================================================================
% BLOCO 4 — AJUSTE DE ε
% =========================================================================
% Em vez de chamar a função diretamente, usamos nossa função auxiliar de resíduo
res  = @(e) calc_residuo(e, Omega_exp', Xhat_exp', gamma1, c1, A);

opts = optimoptions('lsqnonlin','Display','iter-detailed', ...
    'TolFun',1e-12,'TolX',1e-12,'MaxIter',1000);

fprintf('--- Ajuste de ε ---\n');
[eps_fit, resnorm, ~, exitflag] = lsqnonlin(res, eps_inicial, eps_min, eps_max, opts);

% Recalcula os pontos ajustados para extrair o erro relativo
[r_inf_fit, r_sup_fit, ~] = duffing_raizes(Omega_exp', eps_fit, gamma1, c1, A);

Xhat_pts = zeros(size(Xhat_exp)); % Removido o '
for k = 1:length(Xhat_exp)        % Removido o '
    opcoes = [r_inf_fit(k), r_sup_fit(k)];
    opcoes(isnan(opcoes)) = []; % Filtra os NaNs da análise
    
    % Removido o ' do Xhat_exp(k) na linha abaixo
    [~, min_idx] = min(abs(opcoes - Xhat_exp(k))); 
    Xhat_pts(k) = opcoes(min_idx);
end

% Removido o ' do Xhat_exp na linha abaixo também para manter a coerência das dimensões
err_rel = mean(abs(Xhat_pts - Xhat_exp)./(Xhat_exp+1e-8))*100;

% Converte ε adimensional → ℓ dimensional (m⁻²s⁻²)
ell_dim = eps_fit * omega1^2 / w_m^2;

fprintf('\n========================================\n');
fprintf('  ε (adimensional) = %8.2f   [artigo: -59.2]\n',  eps_fit);
fprintf('  ℓ (dimensional)  = %8.0f m⁻²s⁻²  [artigo: -1.44×10⁴]\n', ell_dim);
fprintf('  Resíduo L²       = %.4e\n', resnorm);
fprintf('  Erro rel. médio  = %.2f%%\n', err_rel);
fprintf('  ExitFlag         = %d\n', exitflag);
fprintf('========================================\n\n');

% =========================================================================
% BLOCO 5 — CURVAS DO MODELO (Ω de 0.70 a 1.40)
% =========================================================================
Om_plot = linspace(0.40, 1.60, 3000)';
[r_inf, r_sup, r_mid] = duffing_raizes(Om_plot, eps_fit, gamma1, c1, A);
[r_lin, ~, ~]         = duffing_raizes(Om_plot, 0,       gamma1, c1, A);

% Fase do ramo inferior (só onde r_inf existe)
denom_f = 1 - Om_plot'.^2 + (3/4)*eps_fit*r_inf.^2;
fase    = atan2d(2*gamma1*Om_plot', -denom_f);
fase(isnan(r_inf)) = NaN;

% Limite superior do eixo Y
mask_plot = Om_plot >= 0.70 & Om_plot <= 1.40;
y_max = max([Xhat_exp_pct; r_sup(mask_plot)'*100], [], 'omitnan');

% =========================================================================
% BLOCO 6 — FIGURA 1: Curva de resposta
% =========================================================================
laranja = "#368900";             % Laranja (em hexadecimal)
l = "#E9383F"
fig1 = figure('Name','Duffing fit','Position',[50 50 960 540]);

plot(Omega_exp, Xhat_exp_pct, 'k^', 'MarkerSize',3, 'LineWidth',1.8, ...
    'DisplayName','Experiment', 'MarkerFaceColor','k'); hold on;
plot(Om_plot, r_lin*100, 'Color',l, 'LineWidth',1.4, ...
    'DisplayName','\epsilon = 0  (linear)');
plot(Om_plot, r_inf*100, 'Color', laranja, 'LineStyle', '-', 'LineWidth',2.3, ...
    'DisplayName', sprintf('Duffing  \\epsilon = %.2f ', eps_fit));

plot(Om_plot, r_sup*100, 'Color', laranja,'LineStyle', '-', 'LineWidth',2.3, 'HandleVisibility','off');

plot(Om_plot, r_mid*100, 'Color', laranja,'Linestyle', '--', 'LineWidth',1.6, 'DisplayName','Instable');

plot(Omega_exp, Xhat_exp_pct, 'k^', 'MarkerSize',3, 'LineWidth',1.8, ...
    'DisplayName','Expertiment', 'MarkerFaceColor','k'); hold on;

xlabel('\Omega = f / f_1', 'FontSize',13);
ylabel('X(%)',     'FontSize',13);
title(sprintf('Courbe de réponse du Centre de Masse  |  A=%.2f%%  |  \\epsilon=%.3f  |  \\gamma_1=%.5f  |  c_1=%.4f', ...
    A_pct, eps_fit, gamma1, c1),'FontSize',11);
legend('Location','northwest','FontSize',10);
grid on;
xlim([0.72, 1.30]);
ylim([0, y_max*1.4 + 0.3]);

saveas(fig1, fullfile(pasta_saida,'duffing_curva_resposta.png'));

% =========================================================================
% BLOCO 7 — FIGURA 2: Amplitude + Fase (dois painéis)
% =========================================================================
% fig2 = figure('Name','Duffing — Amplitude e Fase','Position',[50 620 960 620]);
% 
% subplot(2,1,1);
% plot(Omega_exp, Xhat_exp_pct, 'kx', 'MarkerSize',8, 'LineWidth',1.8); hold on;
% plot(Om_plot, r_inf*100, 'r-',  'LineWidth',2.3);
% plot(Om_plot, r_sup*100, 'r-',  'LineWidth',2.3);
% plot(Om_plot, r_mid*100, 'r--', 'LineWidth',1.6);
% plot(Om_plot, r_lin*100, 'Color',[0.35 0.35 0.8], 'LineWidth',1.4);
% ylabel('\hat{X}  (%)', 'FontSize',12);
% legend('Experimento', sprintf('Duffing (\\epsilon=%.1f)', eps_fit), ...
%     '', 'Instável', '\epsilon=0', 'Location','northwest', 'FontSize',9);
% title(sprintf('A=%.2f%%  |  \\epsilon=%.1f  |  \\ell=%.0f m^{-2}s^{-2}  |  \\gamma_1=%.5f', ...
%     A_pct, eps_fit, ell_dim, gamma1), 'FontSize',10);
% grid on; xlim([0.70, 1.40]); ylim([0, y_max*1.15+0.3]);
% 
% subplot(2,1,2);
% plot(Om_plot, fase, 'r-', 'LineWidth',2.3); hold on;
% yline(  0,'k--','0°',   'LabelHorizontalAlignment','left','FontSize',9);
% yline(-90,'k--','-90°', 'LabelHorizontalAlignment','left','FontSize',9);
% yline(-180,'k--','-180°','LabelHorizontalAlignment','left','FontSize',9);
% xlabel('\Omega = f / f_1', 'FontSize',12);
% ylabel('Fase  \phi  (°)', 'FontSize',12);
% ylim([-200, 20]); grid on; xlim([0.70, 1.40]);
% 
% saveas(fig2, fullfile(pasta_saida,'duffing_amplitude_fase.png'));

% =========================================================================
% BLOCO 8 — SALVAR TABELA
% =========================================================================
tab = [Omega_exp, Xhat_exp_pct, Xhat_pts*100];
save(fullfile(pasta_dados,'duffing_comparacao.dat'), 'tab', '-ascii');
fprintf('Figuras e tabela salvos.\n');

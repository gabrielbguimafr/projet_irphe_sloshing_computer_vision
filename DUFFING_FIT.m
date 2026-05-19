% =========================================================================
% DUFFING_FIT.m  (versão corrigida)
% Ajuste do oscilador de Duffing (Seção 4 — Bäuerlein & Avila 2021)
%
% Correções em relação à versão anterior:
%   1. γ₁ é calculado como δ₁/ω₁ (adimensional), NÃO igual a δ₁.
%      A versão anterior usava γ₁ = 0.0618 ≈ δ₁ diretamente,
%      dando amortecimento ~7x maior que o real.
%   2. Usa dados_cm_total_percent.dat [Ω, X̂(%)], sem conversão π/2.
% =========================================================================

clear all; close all;

% =========================================================================
% BLOCO 0 — PARÂMETROS
% =========================================================================
pasta_dados = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\dados_brutos\';
pasta_saida = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\imagens\';

w_tanque_mm = 500;
h_agua_mm   = 400;

A_pct = 0.64;
A     = A_pct / 100;

% δ₁ em s⁻¹ (do ensaio de decaimento). γ₁ = δ₁/ω₁ calculado abaixo.
delta1 = 0.0618;   % <-- substitua pelo seu valor

eps_inicial = -60;
eps_min     = -500;
eps_max     =  50;

% =========================================================================
% BLOCO 1 — CONSTANTES
% =========================================================================
g      = 9.81;
w_m    = w_tanque_mm / 1000;
h_m    = h_agua_mm   / 1000;
omega1 = sqrt(g * (pi/w_m) * tanh(pi * h_m / w_m));
f1_hz  = omega1 / (2*pi);
gamma1 = delta1 / omega1;                          % adimensional
c1     = (8/pi^3) * tanh(pi*h_m/w_m) / (h_m/w_m);

fprintf('ω₁ = %.4f rad/s | f₁ = %.4f Hz\n', omega1, f1_hz);
fprintf('δ₁ = %.4f s⁻¹  | γ₁ = δ₁/ω₁ = %.5f\n', delta1, gamma1);
fprintf('c₁ = %.4f\n\n', c1);

% =========================================================================
% BLOCO 2 — DADOS EXPERIMENTAIS
% dados_cm_total_percent.dat: [Ω,  X̂ (%)]  — já é semi-amplitude/w×100
% =========================================================================
dados        = load(fullfile(pasta_dados, 'dados_cm_total_percent.dat'));
Omega_exp    = dados(:,1);
Xhat_exp_pct = dados(:,2);
Xhat_exp     = Xhat_exp_pct / 100;

fprintf('Dados: %d pts | Ω∈[%.3f,%.3f] | X̂_max=%.2f%%\n\n', ...
    length(Omega_exp), min(Omega_exp), max(Omega_exp), max(Xhat_exp_pct));

% =========================================================================
% BLOCO 3 — FUNÇÃO: raízes do polinômio cúbico em u = X̂²
%
% (9/16)ε²u³ + (3/2)ε(1-Ω²)u² + [(1-Ω²)²+(2γΩ)²]u - (c₁AΩ²)² = 0
%
% Raízes reais positivas:
%   menor  → ramo inferior (estável, partindo do repouso)
%   maior  → ramo superior (estável, histerese)
%   médio  → ramo instável (tracejado)
% =========================================================================


% =========================================================================
% BLOCO 4 — AJUSTE DE ε
% =========================================================================
res = @(e) duffing_raizes(Omega_exp', e, gamma1, c1, A) - Xhat_exp';
opts = optimoptions('lsqnonlin','Display','iter-detailed', ...
    'TolFun',1e-12,'TolX',1e-12,'MaxIter',1000);

fprintf('--- Ajuste de ε ---\n');
[eps_fit, resnorm, ~, exitflag] = lsqnonlin(res, eps_inicial, eps_min, eps_max, opts);

Xhat_pts = duffing_raizes(Omega_exp', eps_fit, gamma1, c1, A)';
err_rel  = mean(abs(Xhat_pts - Xhat_exp)./(Xhat_exp+1e-8))*100;

fprintf('\n========================================\n');
fprintf('  ε ajustado  = %8.2f  (artigo: -59.2)\n', eps_fit);
fprintf('  Resíduo L²  = %.4e\n', resnorm);
fprintf('  Erro rel.   = %.2f%%\n', err_rel);
fprintf('  ExitFlag    = %d\n', exitflag);
fprintf('========================================\n\n');

% =========================================================================
% BLOCO 5 — CURVAS DO MODELO
% =========================================================================
Om_plot  = linspace(min(Omega_exp)*0.97, max(Omega_exp)*1.03, 1200)';
[r_inf, r_sup, r_mid] = duffing_raizes(Om_plot, eps_fit, gamma1, c1, A);
[r_lin, ~, ~]         = duffing_raizes(Om_plot, 0,       gamma1, c1, A);

% Fase do ramo inferior (eq. 4.8)
denom_f = 1 - Om_plot'.^2 + (3/4)*eps_fit*r_inf.^2;
fase    = atan2d(2*gamma1*Om_plot', -denom_f);

% =========================================================================
% BLOCO 6 — FIGURA 1: Curva de resposta
% =========================================================================
fig1 = figure('Name','Duffing fit','Position',[50 50 880 520]);
plot(Omega_exp, Xhat_exp_pct,'kx','MarkerSize',9,'LineWidth',1.8, ...
    'DisplayName','Experimento'); hold on;
plot(Om_plot, r_inf*100,'r-','LineWidth',2.3, ...
    'DisplayName',sprintf('Duffing  \\epsilon=%.1f',eps_fit));
plot(Om_plot, r_sup*100,'r-','LineWidth',2.3,'HandleVisibility','off');
plot(Om_plot, r_mid*100,'r--','LineWidth',1.6,'DisplayName','Instável');
plot(Om_plot, r_lin*100,'Color',[0.35 0.35 0.8],'LineWidth',1.4, ...
    'DisplayName','\epsilon=0  (linear)');

xlabel('\Omega = f / f_1','FontSize',13);
ylabel('X(%)','FontSize',13);
title(sprintf('Curva de resposta do CM  |  A=%.2f%%  |  \\epsilon=%.1f  |  \\gamma_1=%.5f  |  c_1=%.4f', ...
    A_pct, eps_fit, gamma1, c1),'FontSize',11);
legend('Location','northwest','FontSize',10);
grid on;
xlim([min(Om_plot), max(Om_plot)]);
ylim([0, max([Xhat_exp_pct; r_sup*100], [], 'omitnan')*1.15 + 0.5]);
saveas(fig1, fullfile(pasta_saida,'duffing_curva_resposta.png'));

% =========================================================================
% BLOCO 7 — FIGURA 2: Amplitude + Fase
% =========================================================================
% fig2 = figure('Name','Duffing — amp+fase','Position',[50 620 880 620]);
% 
% subplot(2,1,1);
% plot(Omega_exp, Xhat_exp_pct,'kx','MarkerSize',8,'LineWidth',1.8); hold on;
% plot(Om_plot, r_inf*100,'r-','LineWidth',2.3);
% plot(Om_plot, r_sup*100,'r-','LineWidth',2.3);
% plot(Om_plot, r_mid*100,'r--','LineWidth',1.6);
% plot(Om_plot, r_lin*100,'Color',[0.35 0.35 0.8],'LineWidth',1.4);
% ylabel('\hat{X}  (%)','FontSize',12);
% legend('Experimento',sprintf('Duffing (\\epsilon=%.1f)',eps_fit), ...
%     '','Instável','\epsilon=0','Location','northwest','FontSize',9);
% grid on; xlim([min(Om_plot),max(Om_plot)]);
% ylim([0, max([Xhat_exp_pct; r_sup*100],[],'omitnan')*1.15+0.5]);
% title(sprintf('A=%.2f%%  |  \\epsilon=%.1f  |  \\gamma_1=%.5f  |  c_1=%.4f', ...
%     A_pct, eps_fit, gamma1, c1),'FontSize',10);
% 
% subplot(2,1,2);
% plot(Om_plot, fase,'r-','LineWidth',2.3); hold on;
% yline(  0,'k--','0°',  'LabelHorizontalAlignment','left','FontSize',9);
% yline(-90,'k--','-90°','LabelHorizontalAlignment','left','FontSize',9);
% yline(-180,'k--','-180°','LabelHorizontalAlignment','left','FontSize',9);
% xlabel('\Omega = f / f_1','FontSize',12);
% ylabel('Fase  \phi  (°)','FontSize',12);
% ylim([-200 20]); grid on; xlim([min(Om_plot),max(Om_plot)]);
% saveas(fig2, fullfile(pasta_saida,'duffing_amplitude_fase.png'));

% =========================================================================
% BLOCO 8 — SALVAR
% =========================================================================
tab = [Omega_exp, Xhat_exp_pct, Xhat_pts*100];
save(fullfile(pasta_dados,'duffing_comparacao.dat'),'tab','-ascii');
fprintf('Arquivos salvos.\n');

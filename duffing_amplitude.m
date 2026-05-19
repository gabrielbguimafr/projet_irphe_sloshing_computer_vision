% =========================================================================
% BLOCO 3 — MODELO DE DUFFING (balanço harmônico)
%
% Para dado ε e Ω, a amplitude X̂ satisfaz a equação implícita:
%   F(u) = (9/16)·ε²·u³ + (3/2)·ε·(1-Ω²)·u²
%          + [(1-Ω²)² + (2γ₁Ω)²]·u - (c₁·A·Ω²)² = 0
% onde u = X̂².
%
% Isso é um polinômio cúbico em u — resolvemos analiticamente com roots()
% e selecionamos as raízes reais positivas.
% =========================================================================

function Xhat = duffing_amplitude(Omega_vec, epsilon, gamma1, c1, A)
    % Retorna X̂ (adimensional) para cada Ω.
    % Seleciona o ramo estável INFERIOR (partindo do repouso),
    % que corresponde à menor raiz positiva real.
    Xhat = NaN(size(Omega_vec));

    for i = 1:length(Omega_vec)
        Om = Omega_vec(i);

        % Coeficientes do polinômio cúbico em u = X̂²
        %   a3·u³ + a2·u² + a1·u + a0 = 0
        a3 =  (9/16) * epsilon^2;
        a2 =  (3/2)  * epsilon * (1 - Om^2);
        a1 =  (1 - Om^2)^2 + (2*gamma1*Om)^2;
        a0 = -(c1 * A * Om^2)^2;

        if abs(a3) < 1e-14
            % ε ≈ 0: oscilador harmônico linear, solução direta
            u_sol = -a0 / a1;
            if u_sol > 0
                Xhat(i) = sqrt(u_sol);
            end
            continue;
        end

        r = roots([a3, a2, a1, a0]);

        % Filtra: raízes reais e positivas
        tol_imag = 1e-8;
        r_real   = r(abs(imag(r)) < tol_imag);
        r_real   = real(r_real);
        r_pos    = r_real(r_real > 0);

        if isempty(r_pos)
            continue;
        end

        % Ramo inferior: menor X̂ positivo (estável, partindo do repouso)
        Xhat(i) = sqrt(min(r_pos));
    end
end
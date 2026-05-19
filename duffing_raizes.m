% =========================================================================
% BLOCO 3 — FUNÇÃO: ramos de Duffing via polinômio cúbico em u = X̂² (V4)
% =========================================================================
function [r_inf, r_sup, r_mid] = duffing_raizes(Om_vec, eps, gam, c1, A)
    n = length(Om_vec);
    r_inf = NaN(1,n); r_sup = NaN(1,n); r_mid = NaN(1,n);
    n_roots = zeros(1,n);
    all_rpos = cell(1,n);

    % Passo 1: calcula raízes para todos os Ω
    for i = 1:n
        Om = Om_vec(i);
        if abs(eps) < 1e-12
            u = (c1*A*Om^2)^2 / ((1-Om^2)^2+(2*gam*Om)^2);
            v = sqrt(max(0,u));
            r_inf(i) = v; r_sup(i) = v; n_roots(i) = 1;
            all_rpos{i} = v; % Já guardamos a amplitude X
            continue
        end
        a3 = (9/16)*eps^2;
        a2 = (3/2)*eps*(1-Om^2);
        a1 = (1-Om^2)^2 + (2*gam*Om)^2;
        a0 = -(c1*A*Om^2)^2;
        
        r = roots([a3,a2,a1,a0]);
        tol = 1e-7*max(abs(r)+1);
        r_real = real(r(abs(imag(r)) < tol));
        r_pos = sort(r_real(r_real > 0), 'ascend');
        
        n_roots(i) = length(r_pos);
        all_rpos{i} = sqrt(r_pos); % Salvando a raiz quadrada (Amplitude)
    end

    % Passo 2: localiza a região de histerese (3 raízes)
    idx_3 = find(n_roots == 3);

    if isempty(idx_3)
        % Sem histerese — toda raiz única é o ramo inferior
        for i = 1:n
            rp = all_rpos{i};
            if ~isempty(rp), r_inf(i) = rp(1); r_sup(i) = r_inf(i); end
        end
        return
    end

    idx_L = min(idx_3);
    idx_R = max(idx_3);

    % Passo 3: Atribuição contínua e tratamento do "Glitch Numérico"
    for i = 1:n
        rp = all_rpos{i};
        if isempty(rp), continue; end

        if length(rp) == 3
            r_inf(i) = rp(1);
            r_mid(i) = rp(2);
            r_sup(i) = rp(3);
            
        elseif length(rp) == 2
            % Pontos exatos de dobramento (fronteiras da histerese)
            r_inf(i) = rp(1);
            r_sup(i) = rp(2);
            
        elseif length(rp) == 1
            val = rp(1);
            if i < idx_L
                % À esquerda da histerese: única raiz = ramo INFERIOR
                r_inf(i) = val;
            elseif i > idx_R
                % À direita da histerese: única raiz = ramo SUPERIOR
                r_sup(i) = val;
            else
                % GLITCH: 1 raiz encontrada DENTRO da histerese.
                % Para evitar a linha vertical, checamos qual curva está
                % mais próxima usando o passo anterior (i-1).
                if i > 1 && ~isnan(r_inf(i-1)) && ~isnan(r_sup(i-1))
                    dist_inf = abs(val - r_inf(i-1));
                    dist_sup = abs(val - r_sup(i-1));
                    if dist_inf < dist_sup
                        r_inf(i) = val;
                    else
                        r_sup(i) = val;
                    end
                else
                    r_inf(i) = val; % Fallback de segurança
                end
            end
        end
    end
end

% =========================================================================
% FUNÇÃO AUXILIAR PARA O LSQNONLIN
% =========================================================================
function R = calc_residuo(eps, Om_vec, X_exp, gam, c1, A)
    % Calcula as raízes para o epsilon testado pelo otimizador
    [r_inf, r_sup, ~] = duffing_raizes(Om_vec, eps, gam, c1, A);
    
    R = zeros(size(X_exp));
    for k = 1:length(Om_vec)
        % Agrupa os ramos estáveis válidos (ignora os NaNs visuais)
        opcoes = [r_inf(k), r_sup(k)];
        opcoes(isnan(opcoes)) = [];
        
        if isempty(opcoes)
            R(k) = 1e6; % Penalidade alta se não achar raiz (evita crash)
        else
            % Calcula o resíduo em relação ao ramo MAIS PRÓXIMO do ponto experimental
            [~, idx] = min(abs(opcoes - X_exp(k)));
            R(k) = opcoes(idx) - X_exp(k);
        end
    end
end
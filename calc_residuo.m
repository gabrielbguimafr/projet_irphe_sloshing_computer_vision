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
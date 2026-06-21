function y_max_busca_ativo = obter_y_max_busca(freq_atual, y_max_busca_roi, y_max_busca_freq)
% OBTER_Y_MAX_BUSCA  Limite vertical da busca da superfície por frequência.
%
% Retorna o y_max da janela de busca (px na ROI). Algumas frequências
% (tipicamente próximas da ressonância) precisam de limite mais apertado
% para que o fundo escuro do tanque não atraia o perfil detectado.
%
% Entradas:
%   freq_atual       : string da frequência atual (ex: '0930')
%   y_max_busca_roi  : valor default (BLOCO 0)
%   y_max_busca_freq : cell {'freq_string', y_max_px; ...} com overrides
%
% Saída:
%   y_max_busca_ativo : limite vertical de busca a usar neste vídeo
%
% Extraído do BLOCO 4.0 do COD_IRPHE (fatoração V12).

    y_max_busca_ativo = y_max_busca_roi;
    % Se a tabela estiver vazia (todos os overrides comentados), pula a busca
    if isempty(y_max_busca_freq), return; end

    idx_ymax = find(strcmp(y_max_busca_freq(:,1), freq_atual));
    if ~isempty(idx_ymax)
        y_max_busca_ativo = y_max_busca_freq{idx_ymax, 2};
        fprintf('  [y_max filtro] Freq %s → y_max_busca = %d px (default=%d)\n', ...
            freq_atual, y_max_busca_ativo, y_max_busca_roi);
    end
end

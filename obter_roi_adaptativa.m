function [x_min_roi, x_max_roi] = obter_roi_adaptativa(freq_atual, x_min, x_max, freqs_roi_pequena)
% OBTER_ROI_ADAPTATIVA  ROI horizontal adaptativa por frequência.
%
% Para frequências na zona de ressonância (listadas em freqs_roi_pequena)
% pode-se usar uma ROI reduzida em x, que elimina as aberrações causadas
% pela onda quase vertical próxima às paredes. Para as demais frequências
% usa a ROI padrão [x_min, x_max].
%
% A ROI dos DOTS não é afetada — só a ROI da superfície livre.
%
% Entradas:
%   freq_atual        : string da frequência atual (ex: '0950')
%   x_min, x_max      : limites padrão da ROI da superfície (BLOCO 1)
%   freqs_roi_pequena : cell array de strings de frequências que usam ROI reduzida
%
% Saídas:
%   x_min_roi, x_max_roi : limites horizontais da ROI ativa para este vídeo
%
% Extraído do BLOCO 4.0 do COD_IRPHE (fatoração V12).
%
% NOTA: hoje a ROI reduzida usa os mesmos x_min/x_max do default. Para
% efetivamente reduzir, ajuste os valores no ramo `ismember` abaixo
% (ex.: x_min_roi = 435; x_max_roi = 1535;).

    if ismember(freq_atual, freqs_roi_pequena)
        % ROI reduzida: exclui as extremidades onde a onda vertical
        % gera gradientes espúrios nas colunas próximas às paredes.
        x_min_roi = x_min;   % <-- ajuste para a ROI menor de ressonância
        x_max_roi = x_max;   % <-- ajuste para a ROI menor de ressonância
        fprintf('  [ROI adaptativa] Frequência %s → ROI reduzida x=[%d,%d]\n', ...
            freq_atual, x_min_roi, x_max_roi);
    else
        % ROI padrão definida no BLOCO 1
        x_min_roi = x_min;
        x_max_roi = x_max;
    end
end

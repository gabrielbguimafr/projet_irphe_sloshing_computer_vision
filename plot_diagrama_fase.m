function plot_diagrama_fase(freq_num, fase_graus_array, output_folder)
% PLOT_DIAGRAMA_FASE  Diagrama de fase: atraso do CM vs tanque (F9).
%   Esperado: ~0° para Ω<<1 ; −90° na ressonância ; ~−180° para Ω>>1.
%   Salva diagrama_fase_bode.png em output_folder.
% Reutilizável offline: carregue os arrays comparativos e chame esta função.

    f9 = figure('Visible', 'on');
    plot(freq_num, fase_graus_array, 'r-o', 'LineWidth', 1.5, ...
        'MarkerFaceColor', 'r', 'MarkerSize', 4);
    hold on;
    yline(  0, 'k--', '0°',    'LabelHorizontalAlignment', 'left');
    yline(-90, 'k--', '−90°',  'LabelHorizontalAlignment', 'left');
    yline(-180,'k--', '−180°', 'LabelHorizontalAlignment', 'left');
    xlabel('Frequência adimensional  Ω = f / f_1');
    ylabel('Defasagem (graus)');
    title('Diagrama de Fase: Atraso do CM em relação ao Tanque');
    grid on; ylim([-200 20]);
    saveas(f9, fullfile(output_folder, "diagrama_fase_bode.png"));
end

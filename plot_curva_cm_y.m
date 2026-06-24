function plot_curva_cm_y(freq_num, amplitude_total_cm_y_pct_array, f1_hz, output_folder)
% PLOT_CURVA_CM_Y  Curva de resposta do CM VERTICAL — Y_hat (%) (F10-Y).
%   Eixo Y: Y_hat (%) = semi-amplitude do CM vertical / altura d'água estática.
%   Salva amplitude_cm_y_omega.png em output_folder.
%   Análogo a plot_curva_cm.m. Usa Interpreter 'none' nos rótulos para
%   evitar o erro de sintaxe do interpretador TeX em '\hat{}'.
% Reutilizável offline: carregue os arrays comparativos e chame esta função.

    f10y = figure('Visible', 'on');
    plot(freq_num, amplitude_total_cm_y_pct_array, 'mo', 'LineWidth', 2, ...
        'MarkerFaceColor', 'm', 'MarkerSize', 6);
    xlabel('Frequencia adimensional  Omega = f / f_1', 'Interpreter', 'none');
    ylabel('Amplitude  Y_hat  (%)', 'Interpreter', 'none');
    title(sprintf('Oscilacao do CM vertical - Y_hat (%%)  [f_1 = %.3f Hz]', f1_hz), ...
        'Interpreter', 'none');
    grid on;
    saveas(f10y, fullfile(output_folder, "amplitude_cm_y_omega.png"));
end

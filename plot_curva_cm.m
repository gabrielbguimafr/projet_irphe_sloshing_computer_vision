function plot_curva_cm(freq_num, amplitude_total_cm_pct_array, f1_hz, output_folder)
% PLOT_CURVA_CM  Curva de resposta do CM — X_hat (%) (F10).
%   Eixo Y: X_hat (%) = semi-amplitude do CM / largura do tanque.
%   Salva amplitude_cm_omega.png em output_folder.
% Reutilizável offline: carregue os arrays comparativos e chame esta função.

    f10 = figure('Visible', 'on');
    plot(freq_num, amplitude_total_cm_pct_array, 'bo', 'LineWidth', 2, ...
        'MarkerFaceColor', 'b', 'MarkerSize', 6);
    xlabel('Frequência adimensional  Ω = f / f_1');
    ylabel('Amplitude  \hat{X}  (%)');
    title(['Oscilação do CM — X_hat (%)  ' ...
           sprintf('[f_1 = %.3f Hz]', f1_hz)]);
    grid on;
    saveas(f10, fullfile(output_folder, "amplitude_cm_omega.png"));
end

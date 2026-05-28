function plot_curva_resposta(freq_num, media_crista_pct_array, media_vale_pct_array, f1_hz, output_folder)
% PLOT_CURVA_RESPOSTA  Curva de resposta da superfície livre (F4).
%   Eixo Y: ζ/w (%) cristas e vales | Eixo X: Ω adimensional.
%   Salva amplitude_superficie_omega.png em output_folder.
% Reutilizável offline: carregue os arrays comparativos e chame esta função.

    f4 = figure('Visible', 'on');
    hold on;
    plot(freq_num, media_crista_pct_array, 'g-^', 'LineWidth', 1.5, ...
        'MarkerFaceColor', 'g', 'MarkerSize', 6, 'DisplayName', 'Cristas');
    plot(freq_num, media_vale_pct_array,   'm-v', 'LineWidth', 1.5, ...
        'MarkerFaceColor', 'm', 'MarkerSize', 6, 'DisplayName', 'Vales');
    xlabel('Frequência adimensional  Ω = f / f_1');
    ylabel('Amplitude  ζ/w  (%)');
    title(['Curva de Resposta da Superfície Livre  ' ...
           sprintf('[f_1 = %.3f Hz]', f1_hz)]);
    legend('Location', 'northwest'); grid on;
    xlim([min(freq_num)*0.98, max(freq_num)*1.02]);
    ylim([0, max([media_crista_pct_array; media_vale_pct_array])*1.15 + 1]);
    saveas(f4, fullfile(output_folder, "amplitude_superficie_omega.png"));
end

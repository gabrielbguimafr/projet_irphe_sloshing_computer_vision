function plot_cm(tempo, deslocamento_cm_corrigido, output_folder, freq_atual)
% PLOT_CM  Oscilação do centro de massa, DC removido (F5).
%   Salva movimento_cm_064_<freq>.png em output_folder.
% Reutilizável offline: carregue a série do .dat e chame esta função.

    f5 = figure('Visible', 'off');
    plot(tempo, deslocamento_cm_corrigido, 'b', 'LineWidth', 1);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento CM (mm)');
    title(['Oscilação do CM (DC removido) | Freq: ' char(freq_atual)]); grid on;
    saveas(f5, fullfile(output_folder, ["movimento_cm_064_" + freq_atual + ".png"]));
    close(f5);
end

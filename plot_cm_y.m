function plot_cm_y(tempo, deslocamento_cm_y_corrigido, output_folder, freq_atual)
% PLOT_CM_Y  Oscilação do centro de massa VERTICAL (Y), DC removido (F5-Y).
%   Salva movimento_cm_y_064_<freq>.png em output_folder.
%   Análogo a plot_cm.m, mas para o deslocamento vertical do CM.
%   Sinal: positivo = CM acima do repouso. Unidade: mm.
% Reutilizável offline: carregue a série do .dat e chame esta função.

    f5y = figure('Visible', 'off');
    plot(tempo, deslocamento_cm_y_corrigido, 'm', 'LineWidth', 1);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento CM vertical (mm)');
    title(['Oscilação do CM vertical (Y, DC removido) | Freq: ' char(freq_atual)]); grid on;
    saveas(f5y, fullfile(output_folder, ["movimento_cm_y_064_" + freq_atual + ".png"]));
    close(f5y);
end

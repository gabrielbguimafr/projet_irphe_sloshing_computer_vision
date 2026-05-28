function plot_cristas_vales(tempo, maior_amp_pct_time, menor_amp_pct_time, output_folder, freq_atual)
% PLOT_CRISTAS_VALES  Série temporal de cristas e vales em ζ/w (%) (F3).
%   Salva amp_064_freq_<freq>_maior_menor.png em output_folder.
% Reutilizável offline: carregue as séries do .dat e chame esta função.

    f3 = figure('Visible', 'off');
    plot(tempo, maior_amp_pct_time, 'r', 'LineWidth', 1.2); hold on;
    plot(tempo, menor_amp_pct_time, 'b', 'LineWidth', 1.2);
    yline(0, 'k--', 'LineWidth', 0.8);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('\zeta/w (%)');
    title(['\zeta/w — Cristas e Vales | Freq: ' char(freq_atual)]);
    legend('Cristas', 'Vales'); grid on;
    saveas(f3, fullfile(output_folder, ["amp_064_freq_" + freq_atual + "_maior_menor.png"]));
    close(f3);
end

function plot_histerese(posicao_tanque_mm_zero, deslocamento_cm_corrigido, output_folder, freq_atual)
% PLOT_HISTERESE  Ciclo de histerese CM × tanque (F8).
%   Salva fase_ciclo_064_<freq>.png em output_folder.
% Reutilizável offline: carregue as séries do .dat e chame esta função.

    f8 = figure('Visible', 'off');
    plot(posicao_tanque_mm_zero, deslocamento_cm_corrigido, 'b', 'LineWidth', 1.5);
    xlabel('Posição do Tanque (mm)');
    ylabel('Posição do CM (mm)');
    title(['Ciclo de Histerese — Freq: ' char(freq_atual)]);
    grid on; axis equal;
    saveas(f8, fullfile(output_folder, ["fase_ciclo_064_" + freq_atual + ".png"]));
    close(f8);
end

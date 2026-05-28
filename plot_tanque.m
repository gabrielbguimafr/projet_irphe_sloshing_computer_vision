function plot_tanque(tempo, posicao_tanque_mm_zero, output_folder, freq_atual)
% PLOT_TANQUE  Movimento do tanque (excitação) vs tempo (F_tanque).
%   Salva movimento_tanque_064_<freq>.png em output_folder.
% Reutilizável offline: carregue a série do .dat e chame esta função.

    p_tanque = figure('Visible', 'off');
    plot(tempo, posicao_tanque_mm_zero, 'k', 'LineWidth', 1.5);
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Deslocamento (mm)');
    title('Movimento do Tanque (Excitação)'); grid on;
    saveas(p_tanque, fullfile(output_folder, ["movimento_tanque_064_" + freq_atual + ".png"]));
    close(p_tanque);
end

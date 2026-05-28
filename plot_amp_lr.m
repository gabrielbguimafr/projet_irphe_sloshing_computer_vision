function plot_amp_lr(tempo, amp_left_corr, amp_right_corr, output_folder, freq_atual)
% PLOT_AMP_LR  Amplitude esquerda/direita vs tempo (F2).
%   Salva amp_064_freq_<freq>_picos.png em output_folder.
% Reutilizável offline: carregue as séries do .dat e chame esta função.

    f2 = figure('Visible', 'off');
    subplot(2,1,1);
    plot(tempo, amp_left_corr, 'b');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Esquerda'); grid on;
    subplot(2,1,2);
    plot(tempo, amp_right_corr, 'r');
    xlabel('Tempo (s)'); xticks(0:10:max(tempo));
    ylabel('Amplitude (mm)'); title('Amplitude Direita'); grid on;
    saveas(f2, fullfile(output_folder, ["amp_064_freq_" + freq_atual + "_picos.png"]));
    close(f2);
end

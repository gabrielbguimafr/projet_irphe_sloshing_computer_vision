% =========================================================================
% COD_IRPHE_V12.m
% Análise de sloshing por visão computacional
%
% O escopo principal mantém apenas a seleção de parâmetros, o cálculo
% pesado e o salvamento das séries. Features externalizadas em funções
% (mesma pasta):
%   calibrar_paredes.m     — calibração interativa das paredes
%   obter_roi_adaptativa.m — ROI horizontal por frequência
%   obter_y_max_busca.m    — limite vertical de busca por frequência
%   plot_*.m               — uma função por gráfico (reutilizáveis para
%                            re-plotar a partir dos .dat salvos)
%
% Autor: Gabriel
% =========================================================================

clear all; close all;

% =========================================================================
% BLOCO 0 — PARÂMETROS QUE O USUÁRIO DEVE VERIFICAR/AJUSTAR
% =========================================================================

MOSTRAR_FRAMES = false;

% --- Modo de detecção da superfície livre ---
% 'hsv'   → gradiente HSV (canal selecionado por MODO_FILTRO abaixo)
% 'canny' → detecção por Canny — fallback / comparação
MODO_DETECCAO = 'hsv';

% --- Filtro de detecção da superfície ---
% 'V_drop'        → canal V (brilho), min(dV) < -0.001  — setup ÂMBAR
% 'S_rise'        → canal S, max(dS) > +0.005           — branco c/ água saturada
% 'RG_rise'       → R-G, max(d(R-G)) > +0.01            — magenta sobre cinza
% 'M_rise'        → M=R+B-2G, max(dM) > +0.01           — MAGENTA + CREAM (0900)
%                   Análise dos pixels reais mostrou:
%                     • gradiente ~2× maior que R-G isolado
%                     • localiza o pixel certo da superfície
% 'M_zero_cross'  → M=R+B-2G, ZERO-CROSSING (sem threshold de gradiente)
%                   Mesmo canal do M_rise mas detecção via cruzamento de
%                   zero — explora o fato físico que M<0 SEMPRE no ar e
%                   M>0 SEMPRE na água (qualquer setup magenta/cream).
%                   Imune a gradientes espúrios em região puramente de ar
%                   ou puramente de água. Recomendado para SETUPS com
%                   SLOSHING EXTREMO/run-up no vidro (1150).
%                   Cores 0900 e 1150 são essencialmente idênticas; M_rise
%                   funciona em ambos, mas M_zero_cross é mais robusto em
%                   1150 onde o run-up forte causa descolamentos.
MODO_FILTRO = 'V_drop';

% --- Método de tracking dos dots ---
% 'template'    → normxcorr2 com template extraído da calibração + refinamento
%                 sub-pixel. Robusto a baixo contraste e reflexos. Recomendado.
% 'morfologico' → blob escuro via threshold percentil + filtros (área, ecc).
%                 Mais simples mas falha em setups de baixo contraste.
METODO_DOTS = 'template';

% --- Realce do dot para o template matching (setups creme/magenta) ---
% false → canal vermelho puro (comportamento legado, ok p/ 4000 e 1465).
% true  → realce_dot: projeção max(R,B) + bottom-hat, que separa o dot preto
%         do creme E do magenta. Use em setups de baixo contraste.
% IMPORTANTE: ao mudar este flag, RECALIBRE (CALIBRAR_PAREDES=true,
% RECALIBRAR=true) — o template precisa ser extraído com o MESMO realce.
% A validação no BLOCO 3.7 bloqueia se a calibração estiver com flag diferente.
USAR_REALCE_DOT   = false;
METODO_REALCE_DOT = 'tophat';   % 'tophat' (projeção + realce local) | 'canal'

% Cor do overlay translúcido sobre o líquido (R,G,B em 0..255). Visual apenas.
% Pode personalizar conforme o setup (âmbar para V_drop, púrpura para S_rise).
switch MODO_FILTRO
    case 'V_drop',         cor_liquido = [255 180   0];   % âmbar
    case 'S_rise',         cor_liquido = [200  50 200];   % púrpura
    case 'RG_rise',        cor_liquido = [200  50 200];   % púrpura
    case 'M_rise',         cor_liquido = [200  50 200];   % púrpura
    case 'M_zero_cross',   cor_liquido = [200  50 200];   % púrpura
    otherwise,             cor_liquido = [255 180   0];
end

% --- Calibração das paredes por OFFSET ---
%
% Lógica: os dots de rastreamento definem o centro do tanque em cada frame.
% A posição de cada parede interna é constante no referencial do tanque,
% ou seja: offset_L e offset_R (em px, do centro até cada parede) são
% constantes ao longo do vídeo.
%
% Fluxo:
%   CALIBRAR_PAREDES = true  → abre um frame interativo. Clique na borda
%     INTERNA da parede esquerda, depois na direita. Os offsets são
%     calculados em relação ao mid_col daquele frame e salvos em .mat.
%   CALIBRAR_PAREDES = false → carrega os offsets do .mat (se existir)
%     ou usa os valores default abaixo.
%
% Os offsets são negativos para a parede esquerda (está à esquerda do
% centro) e positivos para a parede direita.
CALIBRAR_PAREDES = false;   % mude para false após a primeira calibração

% Offsets default (px do centro até cada parede interna).
% Usados apenas se o .mat não existir e CALIBRAR_PAREDES = false.
% Sinal: esquerda é negativo, direita é positivo.
offset_L_default = -586;   % ajuste com base na geometria do seu setup
offset_R_default =  574;

% Margem de proteção (px) dentro de cada parede calibrada.
% Maior (20-30 px) para escapar do menisco do vidro, onde a água "sobe"
% e cria gradientes de cor verticais que podem ser mais fortes que a
% transição ar→água horizontal — fazendo a detecção mergulhar dentro
% da água nas colunas perto da parede.
margem_parede_px = 2;

% --- Visualização ---
VIS_COLORIDA = true;
alpha_vis    = 0.55;

% =========================================================================
% CALIBRAÇÃO POR DECAIMENTO
% Usa um vídeo onde o motor é ligado e depois parado para calibrar
% y_ref_local e o centro do tanque em repouso (ref_centro_global).
%
% RECALIBRAR = true  → chama calibrar_por_decaimento e salva .mat
% RECALIBRAR = false → carrega .mat salvo (mais rápido no dia-a-dia)
% =========================================================================
RECALIBRAR = true;    % rode com true para regerar o .mat após corrigir parâmetros; depois pode voltar para false

% Vídeo de decaimento usado para calibração
video_decaimento = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\064_1465_1030d.mp4';

% Instante (s) em que o motor para no vídeo de decaimento
t_motor_para = 20.0;

% Instante (s) a partir do qual o líquido está em repouso completo.
% Setamos um valor grande para FORÇAR o uso dos últimos n_frames_calib frames
% do vídeo (momentos finais = linha d'água quase estática + hexapod na posição
% neutra). A função `calibrar_por_decaimento` faz o clamp automaticamente
% para `floor(vid.Duration*fs) - n_frames_calib`.
t_repouso = 9999;

% --- Limite vertical da busca (superfície ABAIXO dos dots no setup 1465) ---
% No setup 1465 a superfície em repouso fica em torno de y ≈ 332 px da ROI.
% Os dots ocupam rows ~140-240 e o fundo escuro do tanque começa em torno
% de row ~549. A busca cobre [y_dot_max - y_min + 20, y_max_busca_ativo],
% i.e. abaixo dos dots e acima do fundo escuro.
y_max_busca_roi = 630;

% Limite vertical por frequência (opcional).
% Frequências nesta tabela substituem y_max_busca_roi para aquela freq.
% Útil quando o fundo escuro do tanque atrai o perfil em algumas gravações
% (tipicamente próximo da ressonância, onde a amplitude do sloshing é alta
% e o gradiente do fundo compete com o da superfície).
% Formato: {'freq_string', y_max_em_px_da_ROI; ...}
% Frequências não listadas usam o default y_max_busca_roi.
y_max_busca_freq = {
    '0900', 555;
    '0910', 555;
    '0920', 555;
    '0930', 555;
    '0940', 555;
    '0950', 555;
    '0960', 555;   % se necessário, descomentar — h_roi atual = 761
};

% --- Dimensões físicas do tanque ---
w_tanque_mm  = 500;
h_agua_mm    = 146.5;

dist_dots_mm = NaN;   % distância real entre dots (mm) — preencha se souber
y_ref_override = NaN; % sobrescrita manual de y_ref_local (px na ROI)

% =========================================================================
% BLOCO 1 — CONFIGURAÇÕES GLOBAIS DE ROI E CAMINHOS
% =========================================================================

% --- ROI principal (janela da superfície livre) ---
y_min = 1530;
y_max = 2336;
x_min = 170;  x_max = 1380;

w_roi = x_max - x_min + 1;   % Largura da ROI: 1081 px
% h_roi = y_max - y_min + 1;   % Altura da ROI:  1011 px

% --- ROI secundária (faixa com os pontos de rastreamento) ---
y_dot_min = 1790;
y_dot_max = 1890;
x_dot_min = x_min;
x_dot_max = x_max;
% --- Paths ---
% freq = {'0900','0905','0910','0915','0920','0925','0930','0935', ...
 % '0940','0945','0950','0955','0960','0970','0980','0990','1000','1010'};
%  %4000R
freq = {'0900','0910','0920','0930', '0940','0950','0960','0970','0980','0990',...
        '1000','1010','1030','1050','1070','1090','1110'}; % 0.293

% freq = {'0960','0970','0980','0990','1000', '1010','1020','1030',...
%         '1040','1050','1080'}; % hauteur 1150

% freq = {'0950','0960','0970','0980','0990','1000','1005', '1010','1015','1020',...
%         '1030','1050','1080'}; % hauteur 1250

% freq = {'0950','0960','0970','0980','0985','0990','0995','1000', '1010','1020','1030',...
%         '1050','1070','1110'}; % hauteur 1350

% freq = {'0970','0980','0990','1000', '1010','1015','1020','1025','1030','1035',...
        % '1040','1050','1060','1080','1100'};
% freq = {'1030d'};
output_folder     = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\imagens\';
output_folder_dat = 'C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\dados_brutos\';

% =========================================================================
% BLOCO 2 — JANELAS TEMPORAIS (regime estacionário)
%         0900  0905 0910 0915 0920 0925 0930 0935 0940 0945 0950 0955 0960 0970 0980 0990 1000 1010
%         0900  0910 0920 0930 0940 0950 0960 0970 0980 0990 1000 1010 1030 1050 1070 1090 1110  
% =========================================================================
% t_inicio = [90,   90,  60,  50,  50,  50,  50,  60,  50,  60,  90,  60,  50,  40,  40,  40,  40,  40];
% t_final  = [140, 140, 110,  90,  90,  95,  95,  95,  80,  80, 140, 100,  80,  60,  60,  65,  70,  65];

%         0900  0910 0920 0930 0940 0950 0960 0970 0980 0990 1000 1010 1030 1050 1070 1090 1110 
t_inicio = [40,   15,  30,  40,  40,  40,  40,  70,  70,  70,  70,  40,   5,   5,   5,   5,   5];
t_final  = [90,   60,  60,  65,  60,  60,  59, 120, 120, 120, 140,  60,  20,  30,  32,  31,  30]; % 0.293

%         0970  0980 0990 1000 1010 1015 1020 1025 1030 1035 1040 1050 1060 1080 1100
% RATIO 0.18
% t_inicio = [ 10,  20,  20,  20,  20,  20,  10,  20,  20,  30,  20,  20,  10,  10,  10];
% t_final  = [40,   40,  40,  40,  40,  40,  40,  40,  40,  60,  35,  40,  30,  30,  30];

%           960  0970 0980 0990 1000 1010 1020 1030 1040 1050 1080 
% RATIO 0.23
% t_inicio = [ 10,   20,  20,  10,  10,  20,  10,  10,  10,  10,  10 ];
% t_final  = [ 40,   40,  40,  40,  40,  40,  40,  40,  40,  30,  40 ];

% t_inicio = [0];
% t_final  = [80];

%            0950  0960  0970 0980 0990 1000 1005 1010 1015 1020 1030 1050 1080
% RATIO 0.25
% t_inicio = [ 10,   20,   20,  10,  10,  20,  30,  30,  40,  30,  30,  10,  10];
% t_final  = [ 40,   40,   40,  50,  50,  60,  90,  90,  70,  60,  60,  40,  40];

%         0950  0960  0970 0980 0985 0990 0995 1000 1010 1020 1030 1050 1070 1110 
% t_inicio= [ 10,   20,   20,  10,  30,  20,  40,  30,  30,  20,  30,  20,  10   10];
% t_final = [ 40,   40,   40,  40,  60,  60,  80,  60,  60,  50,  60,  50,  30   30];

% =========================================================================
% BLOCO 3 — FREQUÊNCIA NATURAL E PRÉ-ALOCAÇÃO DOS VETORES DE RESULTADO
% =========================================================================

    % Frequência natural do modo 1 (relação de dispersão para tanque retangular):
g      = 9.81;
w_m    = w_tanque_mm / 1000;   % 0.5 m
h_m    = h_agua_mm   / 1000;   % 0.4 m
omega1 = sqrt(g * (pi/w_m) * tanh(pi * h_m / w_m));   % rad/s
f1_hz  = omega1 / (2*pi);                              % Hz
fprintf('Frequência natural f₁ = %.4f Hz  (ω₁ = %.4f rad/s)\n', f1_hz, omega1);

media_maior_amp_mm_array      = zeros(length(freq), 1);
media_menor_amp_mm_array      = zeros(length(freq), 1);
media_altura_mm_array         = zeros(length(freq), 1);
media_deslocamento_cm_array   = zeros(length(freq), 1);
media_deslocamento_cm_y_array = zeros(length(freq), 1);   % CM VERTICAL (Y): |Δ| médio por freq (mm)
fase_graus_array              = zeros(length(freq), 1);
amplitude_total_cm_pct_array  = zeros(length(freq), 1);
amplitude_total_cm_y_pct_array = zeros(length(freq), 1);  % CM VERTICAL (Y): Ŷ(%) = semi-amplitude / h_agua

% Amplitudes da superfície livre em % da largura do tanque
media_crista_pct_array        = zeros(length(freq), 1);   % ζ_crista / w * 100  (positivo)
media_vale_pct_array          = zeros(length(freq), 1);   % |ζ_vale|  / w * 100 (positivo)
media_altura_pct_array        = zeros(length(freq), 1);   % (ζ_crista + |ζ_vale|) / w * 100
px_to_mm_array                = zeros(length(freq), 1);   % calibração por vídeo
y_ref_array                   = zeros(length(freq), 1);   % linha d'água por vídeo

% =========================================================================
% BLOCO 3.5 — CALIBRAÇÃO DOS OFFSETS DE PAREDE
%
% Detecta o centro do tanque (mid_col) no frame de referência e pede
% ao usuário que clique nas bordas internas das paredes. Calcula e salva
% os offsets (px do centro até cada parede). Esses offsets são fixos no
% referencial do tanque e se aplicam a todos os frames e vídeos.
% =========================================================================

arquivo_offsets = fullfile(output_folder_dat, 'offsets_paredes.mat');

if isfile(arquivo_offsets) && ~CALIBRAR_PAREDES
    % Carrega offsets já calibrados. Campos novos (templates, dot positions)
    % são opcionais para compatibilidade com .mat antigos.
    S_par = load(arquivo_offsets);
    offset_L_px   = S_par.offset_L_px;
    offset_R_px   = S_par.offset_R_px;
    mid_col_calib = S_par.mid_col_calib;
    if isfield(S_par,'tpl_paredes_L'), tpl_paredes_L = S_par.tpl_paredes_L; else, tpl_paredes_L = []; end
    if isfield(S_par,'tpl_paredes_R'), tpl_paredes_R = S_par.tpl_paredes_R; else, tpl_paredes_R = []; end
    if isfield(S_par,'ref_cx_L_par'),  ref_cx_L_par  = S_par.ref_cx_L_par;  else, ref_cx_L_par  = NaN; end
    if isfield(S_par,'ref_cx_R_par'),  ref_cx_R_par  = S_par.ref_cx_R_par;  else, ref_cx_R_par  = NaN; end
    if isfield(S_par,'ref_cy_L_par'),  ref_cy_L_par  = S_par.ref_cy_L_par;  else, ref_cy_L_par  = NaN; end
    if isfield(S_par,'ref_cy_R_par'),  ref_cy_R_par  = S_par.ref_cy_R_par;  else, ref_cy_R_par  = NaN; end
    fprintf('Offsets de parede carregados: L=%+d px | R=%+d px (ref mid=%d)\n', ...
        offset_L_px, offset_R_px, mid_col_calib);
    if isempty(tpl_paredes_L)
        warning('offsets_paredes.mat sem templates — recomendo CALIBRAR_PAREDES=true para regerar.');
    end

elseif CALIBRAR_PAREDES
    % Calibração interativa: 4 cliques (paredes + dots), gera templates
    video_cal_paredes = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\064_1465_" + freq(1) + ".mp4"];
    params_paredes.y_min     = y_min;     params_paredes.y_max     = y_max;
    params_paredes.x_min     = x_min;     params_paredes.x_max     = x_max;
    params_paredes.usar_realce_dot   = USAR_REALCE_DOT;
    params_paredes.metodo_realce_dot = METODO_REALCE_DOT;
    params_paredes.y_dot_min = y_dot_min; params_paredes.y_dot_max = y_dot_max;
    params_paredes.x_dot_min = x_dot_min; params_paredes.x_dot_max = x_dot_max;

    [offset_L_px, offset_R_px, mid_col_calib, ...
     ref_cx_L_par, ref_cx_R_par, ref_cy_L_par, ref_cy_R_par, ...
     template_L, template_R] = ...
        calibrar_paredes(video_cal_paredes, params_paredes);

    % Aliases para variáveis salvas (paredes guarda os templates como
    % "tpl_paredes_*" para distinguir dos templates da calibração de decaimento)
    tpl_paredes_L = template_L;
    tpl_paredes_R = template_R;

    save(arquivo_offsets, 'offset_L_px', 'offset_R_px', 'mid_col_calib', ...
        'ref_cx_L_par', 'ref_cx_R_par', 'ref_cy_L_par', 'ref_cy_R_par', ...
        'tpl_paredes_L', 'tpl_paredes_R');
    fprintf('  Salvos em: %s\n\n', arquivo_offsets);

else
    % Usa valores default do BLOCO 0 (sem templates → main loop usará morfológico)
    offset_L_px   = offset_L_default;
    offset_R_px   = offset_R_default;
    mid_col_calib = round(w_roi / 2);
    tpl_paredes_L = []; tpl_paredes_R = [];
    ref_cx_L_par  = NaN; ref_cx_R_par = NaN; ref_cy_L_par = NaN; ref_cy_R_par = NaN;
    fprintf('Offsets de parede usando defaults: L=%+d px | R=%+d px\n', ...
        offset_L_px, offset_R_px);
end

% =========================================================================
% BLOCO 3.7 — CALIBRAÇÃO AUTOMÁTICA POR DECAIMENTO
%
% Chama calibrar_por_decaimento.m para obter:
%   y_ref_local      — posição da superfície em repouso (px na ROI)
%   ref_centro_global— posição global do centro do tanque em repouso (px)
%   px_to_mm_calib   — fator de escala calibrado (mm/px)
%
% Esses valores são fixos para todos os vídeos da sessão.
% =========================================================================
arquivo_calib = fullfile(output_folder_dat, 'calibracao_decaimento.mat');

if ~RECALIBRAR && isfile(arquivo_calib)
    S = load(arquivo_calib);
    y_ref_local       = S.y_ref_local;
    ref_centro_global = S.ref_centro_global;
    px_to_mm_calib    = S.px_to_mm_calib;
    % Compatibilidade com .mat antigos: campos opcionais
    if isfield(S,'ref_cx_L_rest'), ref_cx_L_rest = S.ref_cx_L_rest; else, ref_cx_L_rest = NaN; end
    if isfield(S,'ref_cx_R_rest'), ref_cx_R_rest = S.ref_cx_R_rest; else, ref_cx_R_rest = NaN; end
    if isfield(S,'ref_cy_L_rest'), ref_cy_L_rest = S.ref_cy_L_rest; else, ref_cy_L_rest = NaN; end
    if isfield(S,'ref_cy_R_rest'), ref_cy_R_rest = S.ref_cy_R_rest; else, ref_cy_R_rest = NaN; end
    if isfield(S,'template_L'),    template_L    = S.template_L;    else, template_L    = [];  end
    if isfield(S,'template_R'),    template_R    = S.template_R;    else, template_R    = [];  end

    % VALIDAÇÃO CRÍTICA: a calibração precisa ter sido feita com a MESMA ROI
    % dos dots do código atual. Se y_dot_min/max ou x_dot_min/max mudaram, os
    % anchors (ref_cy_*) e templates salvos apontam para o lugar errado e o
    % tracking falha em SILÊNCIO (NCC desaba, dots não detectados). Erro
    % explícito pedindo recalibração — foi exatamente o bug do y_dot_min 1960->1920.
    if isfield(S,'cal_y_dot_min')
        if S.cal_y_dot_min ~= y_dot_min || S.cal_y_dot_max ~= y_dot_max || ...
           S.cal_x_dot_min ~= x_dot_min || S.cal_x_dot_max ~= x_dot_max
            error(['Calibração INCOMPATÍVEL com a ROI dos dots atual:\n' ...
                   '  salva : y_dot=[%d,%d] x_dot=[%d,%d]\n' ...
                   '  atual : y_dot=[%d,%d] x_dot=[%d,%d]\n' ...
                   'Os anchors/templates salvos apontam para o lugar errado. ' ...
                   'Rode com CALIBRAR_PAREDES=true e RECALIBRAR=true para regerar.'], ...
                   S.cal_y_dot_min, S.cal_y_dot_max, S.cal_x_dot_min, S.cal_x_dot_max, ...
                   y_dot_min, y_dot_max, x_dot_min, x_dot_max);
        end
    else
        warning(['Calibração antiga sem carimbo de ROI dos dots — não dá para ' ...
                 'verificar compatibilidade com y_dot_min=%d / x_dot_min=%d ' ...
                 'atuais. Se o tracking dos dots falhar (NCC baixo), recalibre ' ...
                 'com RECALIBRAR=true.'], y_dot_min, x_dot_min);
    end

    % VALIDAÇÃO do realce: o template foi extraído com USAR_REALCE_DOT da
    % calibração; a busca por frame DEVE usar o mesmo flag (senão o NCC cai).
    cal_realce = false;
    if isfield(S,'cal_usar_realce_dot'), cal_realce = logical(S.cal_usar_realce_dot); end
    if cal_realce ~= USAR_REALCE_DOT
        error(['Realce do dot INCOMPATÍVEL: calibração feita com ' ...
               'USAR_REALCE_DOT=%d, mas o código está com %d. O template e a ' ...
               'busca precisam do mesmo realce. Ajuste USAR_REALCE_DOT ou rode ' ...
               'com CALIBRAR_PAREDES=true e RECALIBRAR=true.'], ...
               cal_realce, USAR_REALCE_DOT);
    end

    fprintf('Calibração carregada: y_ref=%d px | centro=%.1f px | px_to_mm=%.6f\n', ...
        y_ref_local, ref_centro_global, px_to_mm_calib);
    if isempty(template_L) || isempty(template_R)
        warning(['Calibração com template ausente (L vazio=%d, R vazio=%d) — ' ...
                 'esse lado cairá no método morfológico. Provável dot na borda ' ...
                 'da ROI dos dots; suba y_dot_min e use RECALIBRAR=true.'], ...
                 isempty(template_L), isempty(template_R));
    end
else
    params_calib.video_path      = video_decaimento;
    params_calib.t_motor_para    = t_motor_para;
    params_calib.t_repouso       = t_repouso;
    params_calib.n_frames_calib  = 180;
    params_calib.y_min           = y_min;
    params_calib.y_max           = y_max;
    params_calib.x_min           = x_min;
    params_calib.x_max           = x_max;
    params_calib.usar_realce_dot   = USAR_REALCE_DOT;
    params_calib.metodo_realce_dot = METODO_REALCE_DOT;
    params_calib.y_dot_min       = y_dot_min;
    params_calib.y_dot_max       = y_dot_max;
    params_calib.x_dot_min       = x_dot_min;
    params_calib.x_dot_max       = x_dot_max;
    params_calib.y_max_busca     = y_max_busca_roi;
    % y_min_busca abaixo dos dots: no setup 1465 a superfície em repouso
    % fica em ROI-row ~332, então a busca começa logo após a faixa dos
    % dots (y_dot_max - y_min + 20 = 259) e vai até y_max_busca_roi (500).
    % Aqui usamos o default sem override de freq — o vídeo de decaimento
    % é de calibração estática, não está na tabela y_max_busca_freq.
    params_calib.y_min_busca     = y_dot_max - y_min + 20;
    params_calib.dist_dots_mm    = dist_dots_mm;
    params_calib.px_to_mm_fallback = 0.431034482758620;
    % Offsets das paredes (calculados em BLOCO 3.5). Restringem a detecção
    % ao interior do tanque, eliminando colunas espúrias fora das paredes.
    params_calib.offset_L_px     = offset_L_px;
    params_calib.offset_R_px     = offset_R_px;
    params_calib.margem_parede_px = margem_parede_px;
    % Filtro HSV: passa a mesma flag/janela usadas no loop principal.
    % Garante que o y_ref calibrado seja consistente com a detecção do main.
    params_calib.modo_filtro     = MODO_FILTRO;
    params_calib.janela_busca    = 200;   % era 150 — captura ondas rápidas em sloshing nonlinear
    % Templates dos dots vindos da calibração interativa de paredes — passa
    % para calibrar_por_decaimento usar template matching (mais robusto que
    % morfológico em setups de baixo contraste).
    params_calib.template_L      = tpl_paredes_L;
    params_calib.template_R      = tpl_paredes_R;
    params_calib.ref_cx_L_seed   = ref_cx_L_par;   % roi_dots coords (seed para busca)
    params_calib.ref_cx_R_seed   = ref_cx_R_par;
    params_calib.ref_cy_L_seed   = ref_cy_L_par;
    params_calib.ref_cy_R_seed   = ref_cy_R_par;
    params_calib.MOSTRAR_CALIB   = true;

    [y_ref_local, ref_centro_global, px_to_mm_calib, ...
     ref_cx_L_rest, ref_cx_R_rest, ref_cy_L_rest, ref_cy_R_rest, ...
     template_L, template_R] = calibrar_por_decaimento(params_calib);

    % Carimbo da ROI dos dots usada nesta calibração — permite validar no
    % carregamento que o código atual usa a MESMA ROI (ver BLOCO 3.7 load).
    cal_y_dot_min = y_dot_min; cal_y_dot_max = y_dot_max;
    cal_x_dot_min = x_dot_min; cal_x_dot_max = x_dot_max;
    cal_usar_realce_dot = USAR_REALCE_DOT;   % flag de realce usado no template
    save(arquivo_calib, 'y_ref_local','ref_centro_global','px_to_mm_calib', ...
        'ref_cx_L_rest','ref_cx_R_rest','ref_cy_L_rest','ref_cy_R_rest', ...
        'template_L','template_R', ...
        'cal_y_dot_min','cal_y_dot_max','cal_x_dot_min','cal_x_dot_max', ...
        'cal_usar_realce_dot');
    fprintf('Calibração salva em: %s\n', arquivo_calib);
end

% =========================================================================
% BLOCO 4 — LOOP PRINCIPAL
% =========================================================================
% Âncora dos dots "carregada" entre vídeos: numa bateria a câmera quase não
% muda, então os dots do vídeo j ficam perto dos do vídeo j-1. A re-aquisição
% busca primeiro numa janela média em torno desta âncora (rápido) e só faz a
% varredura ampla da meia-ROI se essa busca-alvo falhar.
prev_anchor_cx_L = ref_cx_L_rest;  prev_anchor_cy_L = ref_cy_L_rest;
prev_anchor_cx_R = ref_cx_R_rest;  prev_anchor_cy_R = ref_cy_R_rest;

for j = 1:length(freq)

    % =====================================================================
    % BLOCO 4.0 — ROI ADAPTATIVA POR FREQUÊNCIA
    %
    % Para 0.950 e 0.955 (zona de ressonância) usa ROI reduzida em x,
    % que elimina as aberrações causadas pela onda quase vertical.
    % Para todas as outras frequências usa a ROI padrão definida no BLOCO 1.
    %
    % A ROI dos DOTS não muda — ela precisa de cobertura total para
    % detectar os pontos de rastreamento em qualquer posição do tanque.
    % Só a ROI da superfície livre é ajustada.
    % =====================================================================
    freqs_roi_pequena = {'0950'};   % <-- adicione aqui outras se necessário

    % ROI horizontal adaptativa (externalizada em obter_roi_adaptativa.m)
    [x_min_roi, x_max_roi] = obter_roi_adaptativa(freq{j}, x_min, x_max, freqs_roi_pequena);

    % Dimensões da ROI ativa para este vídeo
    w_roi_ativo = x_max_roi - x_min_roi + 1;
    h_roi_ativo = y_max - y_min + 1;   % altura não muda

    % Limite vertical de busca (externalizado em obter_y_max_busca.m): usa
    % override da tabela se disponível, senão o default y_max_busca_roi.
    y_max_busca_ativo = obter_y_max_busca(freq{j}, y_max_busca_roi, y_max_busca_freq);

    nom_video = ["C:\Users\gabri\Desktop\Sloshing\0_64_por_cento\1465\064_1465_" + freq(j) + ".mp4"];
    video     = VideoReader(nom_video);
    nFrames   = floor(video.Duration * video.FrameRate);

    frame_inicial = max(1,       round(t_inicio(j) * video.FrameRate));
    frame_final   = min(nFrames, round(t_final(j)  * video.FrameRate));

    fprintf('Vídeo %s: frames %d–%d  (%.1fs–%.1fs)\n', ...
        freq{j}, frame_inicial, frame_final, t_inicio(j), t_final(j));

    % =====================================================================
    % BLOCO 4.1 — CALIBRACAO px_to_mm A PARTIR DOS DOTS
    % Usa detectar_dots.m (mesma função do tracking principal) para
    % consistência. Primeiro frame: sem prior, função pega o maior blob.
    % =====================================================================
    px_to_mm_video = 0.431034482758620;   % fallback consistente com BLOCO 3.7 (1465)

    % Só lê um frame aqui se houver distância real entre dots (dist_dots_mm).
    % Caso contrário usa o px_to_mm legado e NÃO faz leitura avulsa — evita
    % misturar leitura por índice com a leitura sequencial do loop (era fonte
    % do erro "No more frames available" no VideoReader).
    if ~isnan(dist_dots_mm)
        video.CurrentTime = 0;
        frame_cal = readFrame(video);
        roi_dots_cal = realce_dot(frame_cal(y_dot_min:y_dot_max, x_dot_min:x_dot_max, :), ...
                                  USAR_REALCE_DOT, METODO_REALCE_DOT);

        opts_cal.threshold_metodo = 'percentil';
        opts_cal.threshold_pct    = 1;
        [cx_L_cal, cx_R_cal, ~, ~, ok_L_cal, ok_R_cal] = detectar_dots(roi_dots_cal, opts_cal);

        if ok_L_cal && ok_R_cal
            dist_dots_px = abs(cx_R_cal - cx_L_cal);
            px_to_mm_video = dist_dots_mm / dist_dots_px;
            fprintf('  Calibração: dots a %.1fpx → px_to_mm = %.6f mm/px\n', ...
                dist_dots_px, px_to_mm_video);
        else
            warning('Vídeo %s: dots não detectados no frame 1 — usando px_to_mm legado.', freq{j});
            fprintf('  px_to_mm = %.6f mm/px (legado)\n', px_to_mm_video);
        end
    else
        fprintf('  px_to_mm = %.6f mm/px (legado)\n', px_to_mm_video);
    end
    px_to_mm_array(j) = px_to_mm_video;

    % =====================================================================
    % BLOCO 4.2 — y_ref_local e px_to_mm vindos da calibração (BLOCO 3.7)
    % Os valores são fixos para todos os vídeos da sessão — calculados
    % uma única vez a partir do vídeo de decaimento em repouso. A câmera
    % não se move entre vídeos, então o mesmo valor é válido para todos.
    % =====================================================================
    y_ref_array(j)    = y_ref_local;
    px_to_mm_video    = px_to_mm_calib;
    px_to_mm_array(j) = px_to_mm_video;
    if j == 1
        fprintf('  y_ref=%d px | px_to_mm=%.6f mm/px  [calibração por decaimento]\n', ...
            y_ref_local, px_to_mm_video);
    end

    % Altura estática e largura do tanque em pixels
    altura_estatica_px = h_agua_mm / px_to_mm_video;
    w_tanque_px        = w_tanque_mm / px_to_mm_video;

    % =====================================================================
    % BLOCO 4.3 — INICIALIZAÇÃO DE VETORES
    % =====================================================================
    % surface_profiles (campo ζ(x,t) completo) REMOVIDO: era alocado como
    % NaN(nFrames, w_roi_ativo) — dezenas de MB por vídeo — e preenchido a
    % CADA frame, porém NUNCA era lido, plotado ou salvo. Custo puro (alocação
    % grande + escrita de linha por frame). Se precisar do campo no futuro,
    % realoque aqui e restaure a escrita na PARTE 4 (marcada com comentário).
    amp_left_time       = NaN(nFrames, 1);
    amp_right_time      = NaN(nFrames, 1);
    deslocamento_cm     = NaN(nFrames, 1);
    deslocamento_cm_y   = NaN(nFrames, 1);   % CM vertical (Y) por frame (mm, +=sobe)
    posicao_tanque_time = NaN(nFrames, 1);
    posicao_global_time = NaN(nFrames, 1);
    maior_amp_por_frame = NaN(nFrames, 1);
    menor_amp_por_frame = NaN(nFrames, 1);

    % Inicialização com sementes da calibração:
    %   - posicao_anterior_tanque = ref_centro_global (não 0). Isso garante
    %     que, se o primeiro frame falhar em detectar AMBOS os dots,
    %     center_shift caia no centro calibrado (e não em 0), evitando
    %     mid_col_frame=2 e walls fora da posição.
    %   - last_cx_L/R = posições dos dots em repouso (não NaN). Permite que
    %     detectar_dots use prior espacial JÁ NO PRIMEIRO frame, evitando o
    %     fallback "maior blob" que pode escolher um reflexo ou borda.
    posicao_anterior_tanque  = ref_centro_global;
    perfil_anterior          = NaN(1, w_roi_ativo);
    last_cx_L                = ref_cx_L_rest;   % NaN se calibração antiga
    last_cx_R                = ref_cx_R_rest;
    last_cy_L                = ref_cy_L_rest;   % usado por template matching
    last_cy_R                = ref_cy_R_rest;
    jump_threshold_temporal  = 300;
    primeiro_shift_detectado = false;

    % --- Parâmetros do tracking robusto dos dots (BLOCO 4.4 PARTE 1) ---
    % Estratégia ÂNCORA ADAPTATIVA (corrige o corte do pico positivo):
    %   (a) rastreando: busca ancorada no last_cx, que ACOMPANHA a oscilação
    %       -> a janela nunca corta a excursão do dot (a âncora fixa de fase
    %       arbitrária cortava ~1 px = ~0.4 mm num dos picos);
    %   (b) recuperando / 1º frame: busca ancorada em vid_anchor (repouso REAL
    %       do vídeo = média do 1º período) -> varre toda a faixa ±A;
    %   (c) gate de NCC + gate de PASSO (vs last_cx) + gate de SALTO (vs
    %       repouso) -> rejeitam latch de oclusão ANTES de atualizar last_cx,
    %       evitando deriva;
    %   (d) reconstrução por distância rígida quando só 1 dot é visível.
    dot_search_radius_x = 25;   % raio de busca em x (px)
    dot_search_radius_y = 20;   % raio de busca em y (px)
    dot_score_min       = 0.6;  % NCC mínimo; abaixo => ocluído -> rejeita
    max_dot_jump        = 20;   % salto máx. (px) vs. repouso do vídeo (sanidade)
    max_dot_step        = 10;   % salto máx. (px) entre frames consecutivos (anti-latch)
    dist_dots_x_rest    = ref_cx_R_rest - ref_cx_L_rest;  % distância fixa entre dots
    dist_dots_y_rest    = ref_cy_R_rest - ref_cy_L_rest;

    % Contadores p/ diagnóstico de saúde do tracking (summary após o loop)
    n_recon_L = 0; n_recon_R = 0; n_frames_dots = 0;

    % --- Estado da âncora adaptativa (fix 1+2) ---
    dot_L_ok_prev = false;  dot_R_ok_prev = false;   % dot detectado no frame anterior?
    anchor_refined = false;                          % vid_anchor já virou média do 1º período?
    acc_cx_L = 0; acc_cy_L = 0; acc_cx_R = 0; acc_cy_R = 0; n_acc_anchor = 0;
    % Janela de acumulação ~3 períodos da excitação (média ~ repouso do vídeo)
    f_exc_atual = (str2double(freq{j})/1000) * f1_hz;
    if f_exc_atual > 0
        n_anchor_frames = max(30, round(3 * video.FrameRate / f_exc_atual));
    else
        n_anchor_frames = round(3 * video.FrameRate);
    end

    % =====================================================================
    % BLOCO 4.35 — RE-AQUISIÇÃO DOS DOTS POR VÍDEO
    %
    % A posição média (DC) dos dots difere entre vídeos: a posição de
    % repouso do tanque/câmera não é idêntica em cada gravação. A referência
    % global de calibração (ref_*_rest) só vale exatamente para o vídeo de
    % decaimento; em outros vídeos os dots podem estar deslocados dezenas de
    % px. Ancorar a busca estreita na ref global faz a janela cair na parede
    % (NCC ~0.37) — foi o que aconteceu no 0960.
    %
    % Solução: localizar os dots por busca AMPLA no 1º frame DESTE vídeo e
    % fixar a âncora do vídeo. O loop então ancora nessa posição (busca
    % estreita -> estável a oclusão), correta para cada vídeo.
    % O NCC da aquisição também é logado: se vier baixo, o template realmente
    % não casa com este vídeo (problema de aparência/leitura), não de posição.
    % =====================================================================
    % Inicializa a âncora do vídeo com a ref global; a re-aquisição (busca
    % ampla) é feita DENTRO do loop, no 1º frame, reaproveitando o roi_dots já
    % lido — evita uma leitura extra de frame (read(video,frame_inicial)
    % avulso disparava "No more frames available" no VideoReader).
    vid_anchor_cx_L = ref_cx_L_rest;  vid_anchor_cy_L = ref_cy_L_rest;
    vid_anchor_cx_R = ref_cx_R_rest;  vid_anchor_cy_R = ref_cy_R_rest;
    dots_reacquired = false;

    % =====================================================================
    % BLOCO 4.4 — LOOP DE FRAMES
    % =====================================================================
    % Leitura SEQUENCIAL PURA desde o início (sem seek por CurrentTime, que
    % falhava em todo vídeo após o 1º, e sem read(video,k) por índice, que
    % disparava "No more frames available"). Lê frame a frame em ordem e só
    % processa a janela [frame_inicial, frame_final]. É o modo mais robusto
    % do VideoReader para H.264/VFR grandes. Custo: decodifica os frames
    % antes da janela (descartados), o que é aceitável.
    video.CurrentTime = 0;
    k = 0;

    while hasFrame(video) && k < frame_final
        k = k + 1;
        frame = readFrame(video);
        if k < frame_inicial
            continue;   % pula frames antes da janela de análise
        end
        % (gray = frame(:,:,1) removido daqui: no caminho ativo 'hsv'+colorida
        %  ele não é usado. Os ramos que precisam do canal vermelho — Canny e
        %  visualização cinza — recortam frame(...,1) direto, evitando uma
        %  cópia de canal inteiro por frame.)

        % ==================================================================
        % PARTE 1: RASTREAMENTO DO TANQUE
        %
        % Dois métodos disponíveis via flag METODO_DOTS (BLOCO 0):
        %   'template'    — normxcorr2 com template da calibração. Robusto
        %                   a baixo contraste e reflexos; precisão sub-pixel.
        %                   Recomendado para setups creme/púrpura.
        %   'morfologico' — blob detection (detectar_dots.m). Fallback.
        % ==================================================================
        % roi_dots com realce opcional (flag USAR_REALCE_DOT). Com flag=false
        % retorna o canal vermelho do recorte = idêntico ao gray legado.
        roi_dots = realce_dot(frame(y_dot_min:y_dot_max, x_dot_min:x_dot_max, :), ...
                              USAR_REALCE_DOT, METODO_REALCE_DOT);

        % ============ RE-AQUISIÇÃO DOS DOTS (1º frame do vídeo) ============
        % A posição média (DC) dos dots difere entre vídeos. Localiza os dots
        % neste 1º frame e fixa a âncora DESTE vídeo; o restante do loop ancora
        % aí (busca estreita -> estável a oclusão). Reaproveita o roi_dots já
        % lido (sem read extra).
        %
        % BUSCA EM 2 ESTÁGIOS (rápido -> robusto):
        %   1) Busca-ALVO numa janela média (±acq_radius) em torno da âncora do
        %      VÍDEO ANTERIOR — numa bateria a câmera quase não muda, então quase
        %      sempre acerta aqui, evitando varrer a meia-ROI inteira.
        %   2) Fallback: varredura AMPLA da meia-ROI (last_cx=NaN) só se a
        %      busca-alvo falhar (1º vídeo, ou deslocamento grande de câmera).
        % Loga o NCC: se vier baixo, o template não casa (aparência), não posição.
        if ~dots_reacquired && strcmp(METODO_DOTS,'template') && ...
                (~isempty(template_L) || ~isempty(template_R))
            acq_radius_x = 70;   % janela média da busca-alvo (px)
            acq_radius_y = 45;

            % --- Estágio 1: busca-alvo em torno da âncora do vídeo anterior ---
            opts_acq = struct();
            opts_acq.last_cx_L = prev_anchor_cx_L; opts_acq.last_cy_L = prev_anchor_cy_L;
            opts_acq.last_cx_R = prev_anchor_cx_R; opts_acq.last_cy_R = prev_anchor_cy_R;
            opts_acq.search_radius_x = acq_radius_x;
            opts_acq.search_radius_y = acq_radius_y;
            opts_acq.score_min = 0.45;             % gate frouxo só p/ localizar
            [aqxL, aqxR, aqyL, aqyR, aqokL, aqokR, aqsL, aqsR] = ...
                detectar_dots_template(roi_dots, template_L, template_R, opts_acq);
            acq_modo = 'alvo';

            % --- Estágio 2: fallback de varredura ampla, só se faltar algum lado ---
            if (~isempty(template_L) && ~aqokL) || (~isempty(template_R) && ~aqokR)
                opts_w = struct();
                opts_w.last_cx_L = NaN; opts_w.last_cy_L = NaN;   % meia-ROI inteira
                opts_w.last_cx_R = NaN; opts_w.last_cy_R = NaN;
                opts_w.score_min = 0.45;
                [wxL, wxR, wyL, wyR, wokL, wokR, wsL, wsR] = ...
                    detectar_dots_template(roi_dots, template_L, template_R, opts_w);
                if ~aqokL && wokL, aqxL=wxL; aqyL=wyL; aqokL=wokL; aqsL=wsL; end
                if ~aqokR && wokR, aqxR=wxR; aqyR=wyR; aqokR=wokR; aqsR=wsR; end
                acq_modo = 'amplo';
            end

            % Aceita só se plausível (perto da ref global) e atualiza âncoras
            if aqokL && abs(aqxL-ref_cx_L_rest) < 150 && abs(aqyL-ref_cy_L_rest) < 80
                vid_anchor_cx_L = aqxL; vid_anchor_cy_L = aqyL;
                prev_anchor_cx_L = aqxL; prev_anchor_cy_L = aqyL;
            end
            if aqokR && abs(aqxR-ref_cx_R_rest) < 150 && abs(aqyR-ref_cy_R_rest) < 80
                vid_anchor_cx_R = aqxR; vid_anchor_cy_R = aqyR;
                prev_anchor_cx_R = aqxR; prev_anchor_cy_R = aqyR;
            end

            fprintf(['  Aquisição dots [%s|%s]: L NCC=%.3f@(%.0f,%.0f) ok=%d | ' ...
                     'R NCC=%.3f@(%.0f,%.0f) ok=%d | shift vs ref: L=(%+.0f,%+.0f) R=(%+.0f,%+.0f)\n'], ...
                freq{j}, acq_modo, aqsL, vid_anchor_cx_L, vid_anchor_cy_L, aqokL, ...
                aqsR, vid_anchor_cx_R, vid_anchor_cy_R, aqokR, ...
                vid_anchor_cx_L-ref_cx_L_rest, vid_anchor_cy_L-ref_cy_L_rest, ...
                vid_anchor_cx_R-ref_cx_R_rest, vid_anchor_cy_R-ref_cy_R_rest);

            dots_reacquired = true;
        end

        % ================= DETECÇÃO DOS DOTS (POR LADO) ===================
        % Cada dot é tratado INDEPENDENTEMENTE: template matching no lado que
        % tem template (busca ancorada na referência de repouso) e morfológico
        % no lado sem template. Assim um template vazio (dot perto da borda na
        % calibração) não desliga mais o tracking dos DOIS dots.
        use_tpl   = strcmp(METODO_DOTS, 'template');
        has_tpl_L = use_tpl && ~isempty(template_L);
        has_tpl_R = use_tpl && ~isempty(template_R);

        cx_L_now = NaN; cy_L_now = NaN; dot_L_detectado = false; score_L_dbg = 0;
        cx_R_now = NaN; cy_R_now = NaN; dot_R_detectado = false; score_R_dbg = 0;

        % --- Template matching: ÂNCORA ADAPTATIVA da busca (fix 1+2) ---
        % Rastreando (dot detectado no frame anterior): ancora em last_cx, que
        % ACOMPANHA a oscilação -> a janela nunca corta o pico (era a causa do
        % pico positivo achatado). Recuperando ou 1º frame: ancora em
        % vid_anchor (repouso real do vídeo) p/ varrer toda a faixa ±A.
        if has_tpl_L || has_tpl_R
            if dot_L_ok_prev && ~isnan(last_cx_L)
                anc_cx_L = last_cx_L;        anc_cy_L = last_cy_L;
            elseif ~isnan(vid_anchor_cx_L)
                anc_cx_L = vid_anchor_cx_L;  anc_cy_L = vid_anchor_cy_L;
            else
                anc_cx_L = last_cx_L;        anc_cy_L = last_cy_L;
            end
            if dot_R_ok_prev && ~isnan(last_cx_R)
                anc_cx_R = last_cx_R;        anc_cy_R = last_cy_R;
            elseif ~isnan(vid_anchor_cx_R)
                anc_cx_R = vid_anchor_cx_R;  anc_cy_R = vid_anchor_cy_R;
            else
                anc_cx_R = last_cx_R;        anc_cy_R = last_cy_R;
            end

            opts_dots = struct();
            opts_dots.last_cx_L = anc_cx_L;  opts_dots.last_cy_L = anc_cy_L;
            opts_dots.last_cx_R = anc_cx_R;  opts_dots.last_cy_R = anc_cy_R;
            opts_dots.search_radius_x = dot_search_radius_x;
            opts_dots.search_radius_y = dot_search_radius_y;
            opts_dots.score_min       = dot_score_min;

            [cxL_t, cxR_t, cyL_t, cyR_t, okL_t, okR_t, sL_t, sR_t] = ...
                detectar_dots_template(roi_dots, template_L, template_R, opts_dots);

            % Grava o NCC REAL p/ diagnóstico mesmo quando reprovado no gate
            % (antes ficava 0.000 em falha, escondendo a causa).
            if has_tpl_L, score_L_dbg = sL_t; end
            if has_tpl_R, score_R_dbg = sR_t; end

            if has_tpl_L && okL_t
                cx_L_now = cxL_t; cy_L_now = cyL_t; dot_L_detectado = true;
            end
            if has_tpl_R && okR_t
                cx_R_now = cxR_t; cy_R_now = cyR_t; dot_R_detectado = true;
            end

            if k == frame_inicial || mod(k - frame_inicial, 100) == 0
                fprintf('    [template@frame %d] NCC L=%.3f (%d) | R=%.3f (%d)\n', ...
                    k, score_L_dbg, dot_L_detectado, score_R_dbg, dot_R_detectado);
            end
        end

        % --- Morfológico (lados SEM template, ou método morfológico global) ---
        precisa_morf_L = ~has_tpl_L;
        precisa_morf_R = ~has_tpl_R;
        if precisa_morf_L || precisa_morf_R
            opts_morf = struct();
            opts_morf.last_cx_L        = last_cx_L;
            opts_morf.last_cx_R        = last_cx_R;
            opts_morf.threshold_metodo = 'percentil';
            opts_morf.threshold_pct    = 0.5;
            opts_morf.max_jump_px      = 20;

            [cxL_m, cxR_m, cyL_m, cyR_m, okL_m, okR_m] = ...
                detectar_dots(roi_dots, opts_morf);

            if precisa_morf_L && okL_m
                cx_L_now = cxL_m; cy_L_now = cyL_m; dot_L_detectado = true;
            end
            if precisa_morf_R && okR_m
                cx_R_now = cxR_m; cy_R_now = cyR_m; dot_R_detectado = true;
            end
        end

        % Gate de PASSO (só quando rastreando): a oscilação rígida move o dot
        % < ~1.5 px/frame; um salto grande de 1 frame indica latch de oclusão.
        % Rejeita ANTES de virar last_cx (impede a deriva da âncora).
        if dot_L_ok_prev && dot_L_detectado && ~isnan(last_cx_L) && abs(cx_L_now - last_cx_L) > max_dot_step
            dot_L_detectado = false;
        end
        if dot_R_ok_prev && dot_R_detectado && ~isnan(last_cx_R) && abs(cx_R_now - last_cx_R) > max_dot_step
            dot_R_detectado = false;
        end

        % -----------------------------------------------------------------
        % GATE DE SALTO + RECONSTRUÇÃO POR DISTÂNCIA RÍGIDA
        %
        % 1) Rejeita detecções implausivelmente longe da referência de
        %    repouso (resíduo de oclusão que passou pelo score_min).
        % 2) Se um dot caiu mas o outro está bom, reconstrói o ausente pela
        %    distância fixa entre eles (mesma parede rígida => distância
        %    constante):  R = L + dist  |  L = R - dist. Assim o shift do
        %    tanque continua válido mesmo com um único dot visível.
        % -----------------------------------------------------------------
        if dot_L_detectado && ~isnan(vid_anchor_cx_L) && abs(cx_L_now - vid_anchor_cx_L) > max_dot_jump
            dot_L_detectado = false;
        end
        if dot_R_detectado && ~isnan(vid_anchor_cx_R) && abs(cx_R_now - vid_anchor_cx_R) > max_dot_jump
            dot_R_detectado = false;
        end

        dot_L_reconstruido = false;
        dot_R_reconstruido = false;
        if dot_L_detectado && ~dot_R_detectado && ~isnan(dist_dots_x_rest)
            cx_R_now = cx_L_now + dist_dots_x_rest;
            cy_R_now = cy_L_now + dist_dots_y_rest;
            dot_R_detectado    = true;
            dot_R_reconstruido = true;
        elseif dot_R_detectado && ~dot_L_detectado && ~isnan(dist_dots_x_rest)
            cx_L_now = cx_R_now - dist_dots_x_rest;
            cy_L_now = cy_R_now - dist_dots_y_rest;
            dot_L_detectado    = true;
            dot_L_reconstruido = true;
        end

        n_frames_dots = n_frames_dots + 1;
        if dot_L_reconstruido, n_recon_L = n_recon_L + 1; end
        if dot_R_reconstruido, n_recon_R = n_recon_R + 1; end

        if (dot_L_reconstruido || dot_R_reconstruido) && mod(k - frame_inicial, 100) == 0
            fprintf(['    [recon@frame %d] L_recon=%d R_recon=%d (1 dot ausente — ' ...
                     'reconstruído pela distância rígida)\n'], ...
                k, dot_L_reconstruido, dot_R_reconstruido);
        end

        if dot_L_detectado
            last_cx_L  = cx_L_now;
            last_cy_L  = cy_L_now;
            centroid_L = [cx_L_now, cy_L_now];   % usado na visualização
        end
        if dot_R_detectado
            last_cx_R  = cx_R_now;
            last_cy_R  = cy_R_now;
            centroid_R = [cx_R_now, cy_R_now];   % usado na visualização
        end

        % --- Refino da âncora do vídeo: média dos dots no 1º período (fix 1) ---
        % vid_anchor passa a ser o REPOUSO real do vídeo (média de detecções
        % GENUÍNAS de ambos os dots), não a fase arbitrária do 1º frame. Isso
        % centra a busca de recuperação e o gate de salto. Acumula só frames
        % com os dois dots realmente casados (não reconstruídos).
        if ~anchor_refined && dot_L_detectado && dot_R_detectado && ...
                ~dot_L_reconstruido && ~dot_R_reconstruido
            acc_cx_L = acc_cx_L + cx_L_now;  acc_cy_L = acc_cy_L + cy_L_now;
            acc_cx_R = acc_cx_R + cx_R_now;  acc_cy_R = acc_cy_R + cy_R_now;
            n_acc_anchor = n_acc_anchor + 1;
            if n_acc_anchor >= n_anchor_frames
                vid_anchor_cx_L = acc_cx_L/n_acc_anchor;  vid_anchor_cy_L = acc_cy_L/n_acc_anchor;
                vid_anchor_cx_R = acc_cx_R/n_acc_anchor;  vid_anchor_cy_R = acc_cy_R/n_acc_anchor;
                anchor_refined  = true;
                fprintf(['  Âncora do vídeo refinada (média de %d frames): ' ...
                         'L=(%.1f,%.1f) R=(%.1f,%.1f)\n'], ...
                    n_acc_anchor, vid_anchor_cx_L, vid_anchor_cy_L, ...
                    vid_anchor_cx_R, vid_anchor_cy_R);
            end
        end

        % Estado p/ a âncora adaptativa do próximo frame
        dot_L_ok_prev = dot_L_detectado;
        dot_R_ok_prev = dot_R_detectado;

        % Cálculo do shift do tanque
        % Aceita o primeiro shift só quando AMBOS os dots são detectados
        % no mesmo frame (evita usar centroide obsoleto da memória)
        center_shift = posicao_anterior_tanque;

        if dot_L_detectado && dot_R_detectado
            current_avg_x = (last_cx_L + last_cx_R) / 2;

            % IMPORTANTE: converte centróide para pixel GLOBAL usando x_dot_min,
            % não x_min_roi. A roi_dots sempre usa x_dot_min como origem,
            % independente de qual ROI de superfície está ativa.
            % Usar x_min_roi aqui causaria erro de ~55 px quando a ROI muda.
            posicao_global_atual = current_avg_x + x_dot_min - 1;
            posicao_global_time(k) = posicao_global_atual;

            if ~primeiro_shift_detectado
                center_shift = posicao_global_atual;
                primeiro_shift_detectado = true;
            else
                raw_shift = posicao_global_atual - posicao_anterior_tanque;
                if abs(raw_shift) < 50
                    % alpha = 1 : sem EWMA — usa a detecção crua. Como o
                    % tracking por template matching é sub-pixel preciso
                    % (~0.1 px ≈ 0.04 mm), a suavização EWMA estava
                    % atenuando o sinal sem ganho real. O threshold de 50 px
                    % serve só como guarda contra glitches catastróficos.
                    alpha        = 1.0;
                    center_shift = alpha * posicao_global_atual + (1-alpha) * posicao_anterior_tanque;
                else
                    center_shift = posicao_anterior_tanque;
                end
            end
        end

        posicao_anterior_tanque = center_shift;
        posicao_tanque_time(k)  = center_shift;

        % Coluna do centro do tanque na ROI ativa
        mid_col_frame = round(center_shift - x_min_roi + 1);
        mid_col_frame = max(2, min(w_roi_ativo-1, mid_col_frame));

        % ==================================================================
        % PARTE 2: PAREDES VIA OFFSETS CALIBRADOS + DETECÇÃO DO PERFIL
        % ==================================================================

        % Posição das paredes internas neste frame.
        % Os offsets são constantes no referencial do tanque — basta somá-los
        % ao centro atual (mid_col_frame) rastreado pelos dots.
        % Resultado: as barras ciano acompanham o tanque exatamente.
        col_L_frame = max(1,          round(mid_col_frame + offset_L_px + margem_parede_px));
        col_R_frame = min(w_roi_ativo, round(mid_col_frame + offset_R_px - margem_parede_px));

        if col_R_frame - col_L_frame < 10
            col_L_frame = max(1,          round(mid_col_frame + offset_L_px));
            col_R_frame = min(w_roi_ativo, round(mid_col_frame + offset_R_px));
        end

        col_L_parede = max(1,          round(mid_col_frame + offset_L_px));
        col_R_parede = min(w_roi_ativo, round(mid_col_frame + offset_R_px));

        % Extrai o frame RGB da ROI ativa (pode ser menor para ressonância)
        frame_roi_rgb = frame(y_min:y_max, x_min_roi:x_max_roi, :);

        if strcmp(MODO_DETECCAO, 'hsv')
            % --- Detecção por gradiente HSV (canal escolhido em MODO_FILTRO) ---
            %
            % janela_busca = 270 px : larga o suficiente para acompanhar
            % cristas extremas em sloshing nonlinear (>150 mm acima do
            % repouso a 30 fps). A janela menor (150) perdia o pico em
            % frames de transição rápida, causando achatamento por pchip.
            %
            % O algoritmo coluna-a-coluna é factorado em detectar_superficie.m
            % para garantir que o loop principal E a calibração por decaimento
            % usem EXATAMENTE o mesmo método (mesmo canal HSV, mesmo gradiente,
            % mesmo threshold) — evita discrepância de pixel entre y_ref
            % calibrado e a superfície detectada nos vídeos.
            det_params.modo_filtro      = MODO_FILTRO;
            det_params.col_L            = col_L_frame;
            det_params.col_R            = col_R_frame;
            det_params.w_roi            = w_roi_ativo;
            det_params.perfil_anterior  = perfil_anterior;
            det_params.y_ref_local      = y_ref_local;
            det_params.y_max_busca      = y_max_busca_ativo;
            det_params.janela_busca     = 200;

            perfil = detectar_superficie(frame_roi_rgb, det_params);

            % Máscara construída AQUI mas será RECONSTRUÍDA depois da PARTE 3
            % com o perfil já pós-processado (corrige stripes visuais onde o
            % filloutliers/pchip arrumou detecções espúrias). Mantemos esta
            % construção inicial só como placeholder caso o modo canny precise.
            mascara_liq = false(h_roi_ativo, w_roi_ativo);
            roi_vis = frame_roi_rgb;

        else
            % --- Modo Canny (fallback) ---
            roi_gray     = frame(y_min:y_max, x_min_roi:x_max_roi, 1);
            roi_vis      = repmat(roi_gray, [1,1,3]);
            roi_filtered = imgaussfilt(roi_gray, 2);
            bw_edges     = edge(roi_filtered, 'Canny', [0.02 0.1]);
            bw_dilated   = imdilate(bw_edges, strel('line', 5, 0));
            bw           = bwareaopen(bw_dilated, 50);

            perfil = NaN(1, w_roi_ativo);
            for col = col_L_frame:col_R_frame
                idx = find(bw(1:y_max_busca_ativo, col), 1, 'first');
                if ~isempty(idx), perfil(col) = idx; end
            end

            mascara_liq = false(h_roi_ativo, w_roi_ativo);
        end

        % ==================================================================
        % PARTE 3: FILTRAGEM ESPACIAL DO PERFIL
        %
        % O filloutliers espacial (janela 25) rejeita picos isolados; o
        % pchip reconstrói as lacunas; o movmedian(21) suaviza o resultado.
        % Só o check temporal GLOBAL é mantido: se o perfil inteiro pulou
        % mais de jump_threshold_temporal de uma vez, é provável que seja um
        % artefato global e usa-se o frame anterior. (Não há check temporal
        % por coluna: a superfície salta >80 px entre frames a 30 Hz perto
        % da ressonância, e isso gera NaN artificiais em detecções corretas.)
        % ==================================================================

        % Estágio 1: rejeição de outliers espaciais
        perfil = filloutliers(perfil, 'linear', 'movmedian', 25);

        % Estágio 2: interpola lacunas NaN por PCHIP
        perfil = fillmissing(perfil, 'pchip');

        % Estágio 3: suavização final
        perfil = movmedian(perfil, 21);

        % Estágio 4: consistência temporal global
        if k > frame_inicial
            desvio_max = max(abs(perfil - perfil_anterior), [], 'omitnan');
            if desvio_max > jump_threshold_temporal
                perfil = perfil_anterior;
            end
        end

        % Estágio 5: mascara o perfil fora das paredes.
        % O fillmissing(pchip) extrapola para além das paredes, fazendo a
        % linha vermelha ultrapassar a linha ciano na visualização.
        % Forçamos NaN fora de [col_L_frame, col_R_frame] para que o perfil
        % exibido e o delta_h calculado respeitem exatamente os limites do tanque.
        perfil(1:col_L_frame-1)    = NaN;
        perfil(col_R_frame+1:end)  = NaN;

        perfil_anterior = perfil;

        % Estágio 6: RECONSTRUIR mascara_liq usando o perfil já pós-processado.
        % Antes, mascara_liq era construída com o perfil bruto (PARTE 2) e nunca
        % atualizada após o filloutliers/fillmissing/movmedian. Isso fazia o
        % preenchimento mágenta exibir "stripes" escuros nas colunas onde o
        % filloutliers corrigiu detecções espúrias — mesmo com a linha vermelha
        % (perfil final) correta. Agora a máscara reflete a detecção final.
        % mascara_liq só é consumida na visualização (PARTE 5, dentro de
        % MOSTRAR_FRAMES). Reconstruí-la quando MOSTRAR_FRAMES=false era custo
        % puro (loop por coluna + alocação por frame). Guardado pela flag.
        if MOSTRAR_FRAMES && strcmp(MODO_DETECCAO, 'hsv')
            mascara_liq = false(h_roi_ativo, w_roi_ativo);
            for col = col_L_frame:col_R_frame
                if ~isnan(perfil(col))
                    row_surf = max(1, min(h_roi_ativo, round(perfil(col))));
                    mascara_liq(row_surf:min(y_max_busca_ativo,h_roi_ativo), col) = true;
                end
            end
        end

        % ==================================================================
        % PARTE 4: CÁLCULO DO CENTRO DE MASSA
        %
        % delta_h = y_ref_local - perfil
        %   Positivo: superfície acima do repouso (crista)
        %   Negativo: superfície abaixo do repouso (vale)
        %
        % Centro de massa horizontal (momento de área):
        %   X(t) = Σ(xi · coluna_i) / Σ(coluna_i_estática)
        %
        % O denominador usa APENAS as colunas dentro das paredes do tanque
        % (col_L_frame:col_R_frame), não toda a ROI, para que a normalização
        % seja pela largura real do tanque, consistente com a eq. (7.1) do
        % artigo de Bäuerlein & Avila (2021).
        % ==================================================================
        delta_h = y_ref_local - perfil;   % ζ em pixels
        % (surface_profiles(k,:) = delta_h removido — ver BLOCO 4.3: a matriz
        %  nunca era lida/salva. Restaure esta linha se for usar o campo ζ(x,t).)

        y_cm_row_vis = NaN;   % posição vertical (px ROI) do CM p/ visualização do ponto azul

        if ~isnan(mid_col_frame)
            % Coordenadas X relativas ao centro do tanque (pixels)
            x_coords_relative = (1:w_roi_ativo) - mid_col_frame;

            % Coluna de água total: usada para a soma ponderada
            coluna_agua_px = max(0, altura_estatica_px + delta_h);

            % Apenas as colunas dentro das paredes entram na integral
            valid = ~isnan(coluna_agua_px);
            valid(1:col_L_frame-1)   = false;   % exclui fora da parede esquerda
            valid(col_R_frame+1:end) = false;   % exclui fora da parede direita

            if any(valid)
                % Denominador dinâmico: n_cols_ativas × h_est
                n_cols_ativas    = sum(valid);
                denominador_frame = n_cols_ativas * altura_estatica_px;

                % Numerador: momento de área
                momento = sum(x_coords_relative(valid) .* coluna_agua_px(valid));

                x_cm_relativo_px = momento / denominador_frame;
                deslocamento_cm(k) = x_cm_relativo_px * px_to_mm_video;

                % ----------------------------------------------------------
                % CENTRO DE MASSA VERTICAL (Y) — centroide REAL da área
                %
                % Diferente do CM horizontal (que usa normalização estática
                % pela eq. 7.1 do artigo), o CM vertical é o centroide
                % verdadeiro da seção de água: divide-se pela ÁREA REAL de
                % água (Σ coluna_agua), não pela área estática.
                %
                % Geometria (coords da ROI, y cresce para BAIXO):
                %   fundo_row    = y_ref_local + altura_estatica_px   (fixo)
                %   coluna_agua_i = fundo_row - perfil_i              (altura)
                %   y_centro_i   = fundo_row - coluna_agua_i/2        (meio da coluna)
                %
                % Y_cm = Σ(coluna_agua_i · y_centro_i) / Σ(coluna_agua_i)
                %
                % Deslocamento relativo ao repouso (centroide estático em
                % y_ref_local + altura_estatica_px/2), convertido para mm.
                % Sinal: POSITIVO = CM subiu (acima do repouso). Como a linha
                % da ROI cresce para baixo, usamos (estático - atual).
                % ----------------------------------------------------------
                fundo_row     = y_ref_local + altura_estatica_px;
                y_centro_cols = fundo_row - coluna_agua_px / 2;   % px ROI, por coluna
                area_total_px = sum(coluna_agua_px(valid));

                if area_total_px > 0
                    y_cm_row        = sum(coluna_agua_px(valid) .* y_centro_cols(valid)) / area_total_px;
                    y_cm_row_static = y_ref_local + altura_estatica_px / 2;
                    deslocamento_cm_y(k) = (y_cm_row_static - y_cm_row) * px_to_mm_video;
                    y_cm_row_vis = y_cm_row;   % posição vertical absoluta do CM (px ROI) p/ o ponto azul
                else
                    deslocamento_cm_y(k) = NaN;
                end
            else
                deslocamento_cm(k)   = NaN;
                deslocamento_cm_y(k) = NaN;
            end
        end

        % Amplitudes esquerda/direita relativas ao centro do tanque
        if mid_col_frame > 1 && mid_col_frame < w_roi_ativo
            left_signal  = delta_h(1:mid_col_frame);
            right_signal = delta_h(mid_col_frame+1:end);
            if any(~isnan(left_signal))
                [~, idx] = max(abs(left_signal));
                amp_left_time(k)  = left_signal(idx) * px_to_mm_video;
            end
            if any(~isnan(right_signal))
                [~, idx] = max(abs(right_signal));
                amp_right_time(k) = right_signal(idx) * px_to_mm_video;
            end
        end

        % CRISTAS/VALES por frame — usa PERCENTIL 99/1 em vez de max/min para
        % robustez contra outliers de uma única coluna (run-up no menisco,
        % splashes, gradientes espúrios isolados que sobrevivem ao
        % filloutliers espacial). A onda real tem crista que se estende por
        % 30-50 colunas, então o 99º percentil captura o pico verdadeiro;
        % uma coluna anômala solitária representa menos de 0.1% das colunas
        % e NÃO afeta o percentil. Elimina os "saltos" no gráfico cristas/vales.
        if ~all(isnan(delta_h))
            dh_valid = delta_h(~isnan(delta_h));
            if length(dh_valid) > 10
                maior_amp_por_frame(k) = prctile(dh_valid, 99);
                menor_amp_por_frame(k) = prctile(dh_valid,  1);
            end
        end

        % ==================================================================
        % PARTE 5: VISUALIZAÇÃO FRAME A FRAME (controlada por MOSTRAR_FRAMES)
        % ==================================================================
        if MOSTRAR_FRAMES
            if VIS_COLORIDA && strcmp(MODO_DETECCAO, 'hsv')
                % Visualização: blend translúcido sobre textura original.
                % A cor é definida em BLOCO 0 conforme o MODO_FILTRO (âmbar
                % para V_drop, púrpura para S_rise) para combinar com o setup.
                mascara_d = double(mascara_liq);
                R_bg = double(frame_roi_rgb(:,:,1));
                G_bg = double(frame_roi_rgb(:,:,2));
                B_bg = double(frame_roi_rgb(:,:,3));
                canal_R = alpha_vis*cor_liquido(1)*mascara_d + (1-alpha_vis)*R_bg;
                canal_G = alpha_vis*cor_liquido(2)*mascara_d + (1-alpha_vis)*G_bg;
                canal_B = alpha_vis*cor_liquido(3)*mascara_d + (1-alpha_vis)*B_bg;
                img_vis = uint8(cat(3, canal_R, canal_G, canal_B));
            % Parede interna calibrada (azul) e limite da zona de detecção (ciano)
            % Azul  = borda interna exata da parede (clicada na calibração)
            % Ciano = início da detecção (parede + margem de menisco)
            if col_L_parede >= 1 && col_L_parede <= w_roi_ativo
                img_vis(:, col_L_parede, 1) = 80;
                img_vis(:, col_L_parede, 2) = 180;
                img_vis(:, col_L_parede, 3) = 255;
            end
            if col_R_parede >= 1 && col_R_parede <= w_roi_ativo
                img_vis(:, col_R_parede, 1) = 80;
                img_vis(:, col_R_parede, 2) = 180;
                img_vis(:, col_R_parede, 3) = 255;
            end
            if col_L_frame >= 1 && col_L_frame <= w_roi_ativo
                img_vis(:, col_L_frame, 1) = 0;
                img_vis(:, col_L_frame, 2) = 220;
                img_vis(:, col_L_frame, 3) = 220;
            end
            if col_R_frame >= 1 && col_R_frame <= w_roi_ativo
                img_vis(:, col_R_frame, 1) = 0;
                img_vis(:, col_R_frame, 2) = 220;
                img_vis(:, col_R_frame, 3) = 220;
            end
                imshow(img_vis); hold on;
            else
                roi_show = frame(y_min:y_max, x_min_roi:x_max_roi, 1);
                imshow(roi_show); hold on;
                xline(col_L_frame, 'Color', [0.3 0.8 1], 'LineWidth', 1.5);
                xline(col_R_frame, 'Color', [0.3 0.8 1], 'LineWidth', 1.5);
            end

            plot(1:w_roi_ativo, perfil, 'r', 'LineWidth', 2);
            yline(y_ref_local,  'Color', [1, 0.5, 0], 'LineStyle', '--', 'LineWidth', 2);
            xline(mid_col_frame,'Color', [0, 1, 0],    'LineStyle', '--', 'LineWidth', 1.5);
            xline(w_roi_ativo/2,'Color', [0.5,0.5,0.5],'LineStyle', ':');
            % Centro calibrado em repouso (ref_centro_global) — referência
            % estática para julgar visualmente se o tanque está oscilando
            % simétrico ou enviesado. Magenta pálido pontilhado para não poluir.
            centro_calib_roi = ref_centro_global - x_min_roi + 1;
            if centro_calib_roi >= 1 && centro_calib_roi <= w_roi_ativo
                xline(centro_calib_roi, 'Color', [1, 0.5, 1], ...
                      'LineStyle', ':', 'LineWidth', 0.8);
            end

            offset_y = y_dot_min - y_min;
            if exist('centroid_L','var') && ~isnan(centroid_L(1))
                plot(centroid_L(1), centroid_L(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
            end
            if exist('centroid_R','var') && ~isnan(centroid_R(1))
                plot(centroid_R(1), centroid_R(2) + offset_y, 'go', 'MarkerSize', 5, 'LineWidth', 2);
            end

            % Ponto azul = CENTRO DE MASSA 2D real do líquido.
            %   X: centro do tanque + deslocamento horizontal do CM
            %   Y: posição vertical absoluta do CM (y_cm_row_vis), de modo que
            %      o ponto também oscila verticalmente (sobe/desce com o CM).
            % O CM vertical fica no meio da coluna de água (abaixo de y_ref) e
            % oscila a ~2× a frequência de excitação (mode-1: volume conservado).
            % Fallback p/ y_ref_local se o CM vertical não foi calculado no frame.
            if ~isnan(deslocamento_cm(k))
                cm_plot_x = mid_col_frame + (deslocamento_cm(k) / px_to_mm_video);
                if ~isnan(y_cm_row_vis)
                    cm_plot_y = y_cm_row_vis;
                else
                    cm_plot_y = y_ref_local;
                end
                plot(cm_plot_x, cm_plot_y, 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 6);
            end

            title(sprintf('Frame %d | y\\_ref=%d | L=%d R=%d | %s/%s', ...
                k, y_ref_local, col_L_frame, col_R_frame, MODO_DETECCAO, MODO_FILTRO));
            drawnow; hold off;
        end

    end % fim do loop de frames

    % --- Diagnóstico de saúde do tracking dos dots ---
    % Distingue oclusão PONTUAL (poucos %) de perda PERSISTENTE (um dot nunca
    % é detectado -> reconstruído quase sempre), que indica problema de
    % calibração (template vazio / dot na borda da ROI), não a onda.
    if n_frames_dots > 0
        frac_L = 100 * n_recon_L / n_frames_dots;
        frac_R = 100 * n_recon_R / n_frames_dots;
        fprintf('  Reconstrução de dots: L=%.0f%% R=%.0f%% dos frames\n', frac_L, frac_R);
        if frac_L > 30 || frac_R > 30
            warning(['Um dot foi reconstruído em >30%% dos frames (L=%.0f%%, ' ...
                     'R=%.0f%%). Isso NAO é oclusão pontual: indica detecção ' ...
                     'falhando de forma persistente nesse lado (provável ' ...
                     'template vazio ou dot na borda da ROI). Suba y_dot_min ' ...
                     'e recalibre (CALIBRAR_PAREDES=true, RECALIBRAR=true).'], ...
                     frac_L, frac_R);
        end
    end

    % =====================================================================
    % BLOCO 4.5 — REMOCAO DO OFFSET DC

    % Referencia do tanque: posicao media dos dots na janela estacionaria
    pos_global_valida = posicao_global_time(frame_inicial:frame_final);
    pos_global_valida = pos_global_valida(~isnan(pos_global_valida));

    % Posição de repouso do tanque: vem da calibração por decaimento.
    % Isso corrige o desalinhamento da linha verde que oscilava mais
    % para um lado — a referência agora é o centro real em repouso.
    ref_dots_x_calculada = ref_centro_global;
    fprintf('  ref_dots_x (calibração): %.2f px\n', ref_dots_x_calculada);

    % Posição do tanque em mm, centrada em zero
    posicao_tanque_corrigida = posicao_tanque_time - ref_dots_x_calculada;
    posicao_tanque_mm_zero   = posicao_tanque_corrigida * px_to_mm_video;
    posicao_tanque_mm_zero   = posicao_tanque_mm_zero - mean(posicao_tanque_mm_zero(~isnan(posicao_tanque_mm_zero)));

    % Offset DC: media do CM na janela estacionaria
    cm_janela   = deslocamento_cm(frame_inicial:frame_final);
    offset_dc   = mean(cm_janela, 'omitnan');
    deslocamento_cm_corrigido = deslocamento_cm - offset_dc;

    % Offset DC do CM VERTICAL (Y): mesma lógica do CM horizontal
    cm_y_janela = deslocamento_cm_y(frame_inicial:frame_final);
    offset_dc_y = mean(cm_y_janela, 'omitnan');
    deslocamento_cm_y_corrigido = deslocamento_cm_y - offset_dc_y;

    fprintf('  Offset DC CM removido: %.4f mm | CM-Y: %.4f mm | ref_dots_x: %.2f px\n', ...
        offset_dc, offset_dc_y, ref_dots_x_calculada);

    % =====================================================================
    % BLOCO 4.6 — CALCULO DA FASE (Bäuerlein & Avila 2021, eq. 4.5-4.8)
    %
    % O artigo modela:
    %   ẍ + 2δ₁ẋ + ω₁²x + εx³ = c₁·xa·ω²·cos(ωt)                         (4.5)
    % cujo lado direito é proporcional à POSIÇÃO DO TANQUE (~cos(ωt)).
    %
    % A solução é x = x̂·cos(ωt + φ)                                       (4.6)
    % onde x é o CM e φ é a fase RELATIVA AO FORÇAMENTO.
    %
    % Comportamento esperado da defasagem CM em relação ao tanque:
    %   • Ω << 1     →  Δφ ≈   0°   (CM em fase, resposta quasi-estática)
    %   • Ω = Ω_res  →  Δφ = −90°   (CM atrasado 1/4 de período)
    %   • Ω >> 1     →  Δφ ≈ −180°  (CM em oposição de fase)
    %
    % IMPLEMENTAÇÃO CORRIGIDA — fit duplo:
    %   Como frame_inicial é arbitrário, NÃO podemos assumir que o tanque
    %   está em cos(ωt) no t_local=0. Em vez disso, fittamos AMBOS os sinais
    %   na mesma base trig e tomamos a DIFERENÇA das fases — isso elimina
    %   a fase absoluta arbitrária comum aos dois sinais.
    %
    %   Para cada sinal y(t) = A·cos(ωt) + B·sin(ωt) ≡ x̂·cos(ωt + φ):
    %     A = x̂ cos(φ)  →  φ = atan2(-B, A)
    %     x̂ = sqrt(A² + B²)
    %
    %   Defasagem do CM relativa ao tanque:
    %     Δφ = φ_CM − φ_TANQUE  (sinal natural; negativo = CM atrasa o tanque)
    %     wrap para (−π, π].
    %
    % VERSÃO ANTERIOR (sonnet 4.6): fittava só o CM e implicitamente assumia
    % φ_TANQUE = 0 no início do bloco, o que SÓ vale por coincidência se
    % frame_inicial cair exatamente quando o tanque está no máximo. Por
    % isso o diagrama_fase_bode ficava caótico (variação de >100° entre
    % frequências vizinhas sem padrão físico).
    % =====================================================================

    Omega_adim    = str2double(freq{j}) / 1000;
    freq_hz_atual = Omega_adim * f1_hz;          % Hz real de excitação
    omega_atual   = 2 * pi * freq_hz_atual;       % rad/s real

    valid_idx = frame_inicial:frame_final;
    valid_idx = valid_idx(~isnan(deslocamento_cm_corrigido(valid_idx)) & ...
                          ~isnan(posicao_tanque_mm_zero(valid_idx)));

    if length(valid_idx) > round(2 * video.FrameRate)
        t_local = (valid_idx - valid_idx(1))' / video.FrameRate;   % s, começa em 0
        C_mat   = [cos(omega_atual * t_local), sin(omega_atual * t_local)];

        % --- Fit do TANQUE (forçamento) ---
        y_tanque_fit = detrend(posicao_tanque_mm_zero(valid_idx));
        coefs_t      = C_mat \ y_tanque_fit;
        A_t          = coefs_t(1);
        B_t          = coefs_t(2);
        phi_tanque   = atan2(-B_t, A_t);
        amp_tanque   = sqrt(A_t^2 + B_t^2);

        % --- Fit do CM (resposta) ---
        y_cm_fit = detrend(deslocamento_cm_corrigido(valid_idx));
        coefs_c  = C_mat \ y_cm_fit;
        A_c      = coefs_c(1);
        B_c      = coefs_c(2);
        phi_cm   = atan2(-B_c, A_c);
        amp_cm   = sqrt(A_c^2 + B_c^2);

        % --- Defasagem do CM relativa ao tanque ---
        % Δφ = φ_CM − φ_TANQUE, wrap em (−π, π].
        % Convenção do artigo: 0° (Ω<<1) → −90° (Ω=res) → −180° (Ω>>1).
        delta_phi_rad = phi_cm - phi_tanque;
        delta_phi_rad = mod(delta_phi_rad + pi, 2*pi) - pi;
        fase_graus_array(j) = rad2deg(delta_phi_rad);

        fprintf(['  Fase: tanque=%.1f° (amp=%.2fmm) | CM=%.1f° (amp=%.2fmm) | ' ...
                 'Δφ=%.1f°\n'], ...
            rad2deg(phi_tanque), amp_tanque, ...
            rad2deg(phi_cm),     amp_cm, ...
            fase_graus_array(j));
    else
        fase_graus_array(j) = NaN;
        fprintf('  Fase: insuficientes pontos válidos\n');
    end

    % =====================================================================
    % BLOCO 4.7 — AMPLITUDE DO CM: X_hat = semi-amplitude / w
    % X_hat(%) = media(picos_pos + picos_neg)/2 / w_tanque * 100
    cm_janela_corrigida = deslocamento_cm_corrigido(frame_inicial:frame_final);
    cm_limpo = cm_janela_corrigida(~isnan(cm_janela_corrigida));

    if length(cm_limpo) > 10
        amp_estimada     = (max(cm_limpo) - min(cm_limpo)) / 2;
        min_proeminencia = max(0.05, 0.10 * amp_estimada);

        [pks, ~] = findpeaks( cm_limpo, 'MinPeakProminence', min_proeminencia);
        if isempty(pks), pks = max(cm_limpo); end

        [vls, ~] = findpeaks(-cm_limpo, 'MinPeakProminence', min_proeminencia);
        if isempty(vls), vls = -min(cm_limpo); end

        x_hat_semi_pos = mean(pks);   % semi-amplitude lado positivo (mm)
        x_hat_semi_neg = mean(vls);   % semi-amplitude lado negativo (mm, positivo)

        % Semi-amplitude média
        x_hat_mm = (x_hat_semi_pos + x_hat_semi_neg) / 2;

        % X_hat(%) = semi-amplitude / largura do tanque * 100
        amplitude_total_cm_pct_array(j) = (x_hat_mm / w_tanque_mm) * 100;
    else
        x_hat_mm = NaN;
        amplitude_total_cm_pct_array(j) = NaN;
    end

    fprintf('  X_hat semi = %.2f mm  ->  X_hat = %.2f%%\n', x_hat_mm, amplitude_total_cm_pct_array(j));

    % =====================================================================
    % BLOCO 4.7-Y — AMPLITUDE DO CM VERTICAL: Y_hat = semi-amplitude / base
    % Mesma lógica do X_hat, mas a NORMALIZAÇÃO é pela ALTURA D'ÁGUA estática
    % (h_agua_mm), pois o movimento é vertical. Para comparar diretamente com
    % o X (normalizado pela largura), troque norm_base_y_mm por w_tanque_mm.
    norm_base_y_mm = h_agua_mm;   % base de normalização do Ŷ(%) (vertical)

    cm_y_janela_corrigida = deslocamento_cm_y_corrigido(frame_inicial:frame_final);
    cm_y_limpo = cm_y_janela_corrigida(~isnan(cm_y_janela_corrigida));

    if length(cm_y_limpo) > 10
        amp_estimada_y     = (max(cm_y_limpo) - min(cm_y_limpo)) / 2;
        min_proeminencia_y = max(0.05, 0.10 * amp_estimada_y);

        [pks_y, ~] = findpeaks( cm_y_limpo, 'MinPeakProminence', min_proeminencia_y);
        if isempty(pks_y), pks_y = max(cm_y_limpo); end

        [vls_y, ~] = findpeaks(-cm_y_limpo, 'MinPeakProminence', min_proeminencia_y);
        if isempty(vls_y), vls_y = -min(cm_y_limpo); end

        y_hat_semi_pos = mean(pks_y);
        y_hat_semi_neg = mean(vls_y);
        y_hat_mm = (y_hat_semi_pos + y_hat_semi_neg) / 2;

        amplitude_total_cm_y_pct_array(j) = (y_hat_mm / norm_base_y_mm) * 100;
    else
        y_hat_mm = NaN;
        amplitude_total_cm_y_pct_array(j) = NaN;
    end

    fprintf('  Y_hat semi = %.2f mm  ->  Y_hat = %.2f%%\n', y_hat_mm, amplitude_total_cm_y_pct_array(j));

    % =====================================================================
    % BLOCO 4.8 — MEDIAS POR VIDEO (cristas, vales, CM)
    maior_amp_mm = maior_amp_por_frame * px_to_mm_video;
    menor_amp_mm = menor_amp_por_frame * px_to_mm_video;

    % Filtro temporal: rejeita saltos isolados em uma única frame que
    % escaparam do percentil espacial (ex: gradiente espúrio sincronizado
    % em mais de 1% das colunas no mesmo frame, raro mas possível).
    % movmedian janela=5 frames + filloutliers com threshold 3σ.
    maior_amp_mm = filloutliers(maior_amp_mm, 'linear', 'movmedian', 5, 'ThresholdFactor', 3);
    menor_amp_mm = filloutliers(menor_amp_mm, 'linear', 'movmedian', 5, 'ThresholdFactor', 3);

    % Média das cristas e vales no regime estacionário
    crista_janela = maior_amp_mm(frame_inicial:frame_final);
    vale_janela   = menor_amp_mm(frame_inicial:frame_final);

    media_maior_amp_mm_array(j) = mean(crista_janela(~isnan(crista_janela)));
    media_menor_amp_mm_array(j) = mean(vale_janela(~isnan(vale_janela)));
    media_altura_mm_array(j)    = media_maior_amp_mm_array(j) - media_menor_amp_mm_array(j);
    cm_abs = abs(deslocamento_cm_corrigido(~isnan(deslocamento_cm_corrigido)));
    media_deslocamento_cm_array(j) = mean(cm_abs);
    cm_y_abs = abs(deslocamento_cm_y_corrigido(~isnan(deslocamento_cm_y_corrigido)));
    media_deslocamento_cm_y_array(j) = mean(cm_y_abs);

    % Normaliza pela largura do tanque → ζ/w (%)
    %   Cristas: positivo (superfície acima do repouso)
    %   Vales: valor absoluto (superfície abaixo do repouso, salvo como positivo para o plot)
    media_crista_pct_array(j)  =  (media_maior_amp_mm_array(j) / w_tanque_mm) * 100;
    media_vale_pct_array(j)    = -(media_menor_amp_mm_array(j) / w_tanque_mm) * 100;
    media_altura_pct_array(j)  =   media_crista_pct_array(j) + media_vale_pct_array(j);

    fprintf('  ζ_crista/w = %.2f%%  |  ζ_vale/w = %.2f%%  |  ΔX CM médio = %.2f mm\n', ...
        media_crista_pct_array(j), media_vale_pct_array(j), media_deslocamento_cm_array(j));

    % =====================================================================
    % BLOCO 4.9 — PLOTS E SALVAMENTO DO VÍDEO ATUAL
    % =====================================================================
    tempo = (1:nFrames) / video.FrameRate;

    % Correção de DC nas séries de amplitude esq/dir
    amp_left_time_corrigido  = amp_left_time  - mean(amp_left_time(~isnan(amp_left_time)));
    amp_right_time_corrigido = amp_right_time - mean(amp_right_time(~isnan(amp_right_time)));

    % Cristas e vales em ζ/w (%) — necessários para o plot e para o salvamento
    maior_amp_pct_time = (maior_amp_mm / w_tanque_mm) * 100;   % cristas (positivo)
    menor_amp_pct_time = (menor_amp_mm / w_tanque_mm) * 100;   % vales   (negativo)

    % Plots por-vídeo (funções externalizadas, reutilizáveis offline)
    plot_amp_lr(tempo, amp_left_time_corrigido, amp_right_time_corrigido, output_folder, freq{j});       % F2
    plot_cristas_vales(tempo, maior_amp_pct_time, menor_amp_pct_time, output_folder, freq{j});            % F3
    plot_cm(tempo, deslocamento_cm_corrigido, output_folder, freq{j});                                    % F5
    plot_cm_y(tempo, deslocamento_cm_y_corrigido, output_folder, freq{j});                                % F5-Y
    plot_tanque(tempo, posicao_tanque_mm_zero, output_folder, freq{j});                                   % F_tanque
    plot_histerese(posicao_tanque_mm_zero, deslocamento_cm_corrigido, output_folder, freq{j});            % F8

    % =====================================================================
    % Salva séries temporais. Cada arquivo guarda [tempo, série] (Nx2),
    % exceto onde indicado, permitindo re-plotar offline os gráficos por-
    % vídeo: basta carregar via load('...dat') e chamar a função plot_*.
    % =====================================================================
    data_com_tanque = [tempo', deslocamento_cm_corrigido];
    save(fullfile(output_folder_dat, "dados_movimento_cm_" + freq(j) + ".dat"), ...
        'data_com_tanque', '-ascii');

    % Movimento do CM VERTICAL (Y) (F5-Y): [tempo, deslocamento_cm_y]
    data_cm_y = [tempo', deslocamento_cm_y_corrigido];
    save(fullfile(output_folder_dat, "dados_movimento_cm_y_" + freq(j) + ".dat"), ...
        'data_cm_y', '-ascii');
    save(fullfile(output_folder_dat, "dados_amplitudes_" + freq(j) + ".dat"), ...
        'media_maior_amp_mm_array', '-ascii');

    % Movimento do tanque (Nx1, formato original preservado). O eixo de
    % tempo é recuperável da coluna 1 de dados_movimento_cm_*.dat.
    save(fullfile(output_folder_dat, "dados_movimento_tanque_" + freq(j) + ".dat"), ...
        'posicao_tanque_mm_zero', '-ascii');

    % Amplitude esquerda/direita corrigidas (F2): [tempo, esq, dir]
    data_amp_lr = [tempo', amp_left_time_corrigido, amp_right_time_corrigido];
    save(fullfile(output_folder_dat, "dados_amp_lr_" + freq(j) + ".dat"), ...
        'data_amp_lr', '-ascii');

    % Cristas e vales em ζ/w % (F3): [tempo, cristas, vales]
    data_cristas_vales = [tempo', maior_amp_pct_time, menor_amp_pct_time];
    save(fullfile(output_folder_dat, "dados_cristas_vales_" + freq(j) + ".dat"), ...
        'data_cristas_vales', '-ascii');

    % =====================================================================
    % PLOTS COMPARATIVOS INCREMENTAIS (sobrescrevem a cada freq processada).
    % Permite ver as curvas de resposta crescerem em tempo real sem precisar
    % esperar todo o loop terminar. O BLOCO 5 final serve só para gerar o
    % plot completo (overwrite com todas as freqs) caso o loop complete.
    % =====================================================================
    freq_num_acum = cellfun(@(f) str2double(regexprep(f,'[^\d.]',''))/1000, freq(1:j));
    try
        plot_curva_resposta(freq_num_acum, ...
            media_crista_pct_array(1:j), media_vale_pct_array(1:j), ...
            f1_hz, output_folder);                                          % F4 parcial
        plot_diagrama_fase(freq_num_acum, fase_graus_array(1:j), ...
            output_folder);                                                  % F9 parcial
        plot_curva_cm(freq_num_acum, amplitude_total_cm_pct_array(1:j), ...
            f1_hz, output_folder);                                          % F10 parcial
        plot_curva_cm_y(freq_num_acum, amplitude_total_cm_y_pct_array(1:j), ...
            f1_hz, output_folder);                                          % F10-Y parcial
    catch ME
        warning('Plot comparativo incremental falhou (%s) — continuando.', ...
            ME.message);
    end

    % Salvamento incremental dos .dat agregados (sobrescrevem a cada freq)
    data_cm_pct_partial   = [freq_num_acum', amplitude_total_cm_pct_array(1:j)];
    data_cm_y_pct_partial = [freq_num_acum', amplitude_total_cm_y_pct_array(1:j)];
    data_superficie_partial = [freq_num_acum', ...
        media_crista_pct_array(1:j), media_vale_pct_array(1:j), ...
        media_altura_pct_array(1:j)];
    data_fase_partial     = [freq_num_acum', fase_graus_array(1:j)];
    save(fullfile(output_folder_dat, "dados_cm_total_percent.dat"),   'data_cm_pct_partial',     '-ascii');
    save(fullfile(output_folder_dat, "dados_cm_y_total_percent.dat"), 'data_cm_y_pct_partial',   '-ascii');
    save(fullfile(output_folder_dat, "dados_superficie_percent.dat"), 'data_superficie_partial', '-ascii');
    save(fullfile(output_folder_dat, "dados_fase.dat"),               'data_fase_partial',       '-ascii');

    close all;
    clear maior_amp_mm menor_amp_mm amp_left_time amp_right_time ...
          deslocamento_cm deslocamento_cm_corrigido posicao_tanque_mm_zero cm_janela cm_limpo ...
          deslocamento_cm_y deslocamento_cm_y_corrigido cm_y_janela cm_y_limpo;

end % fim do loop de frequências

% =========================================================================
% BLOCO 5 — PLOTS FINAIS COMPARATIVOS
% Eixo X: freq_num = Omega (0.900–1.010, normalizado pela frequência natural)
%
% Estes plots JÁ FORAM gerados incrementalmente dentro do loop (BLOCO 4.9),
% sobrescrevendo a cada freq processada. Esta seção final apenas confirma
% o overwrite final com TODAS as freqs — útil se o usuário rodou o loop até
% o fim. Se o loop falhou no meio, os plots incrementais já refletem o
% estado parcial até a última freq bem-sucedida.
% =========================================================================

% freq_num = [0.900, 0.905, 0.910, 0.915, 0.920, 0.925, 0.930, 0.935, ...
%             0.940, 0.945, 0.950, 0.955, 0.960, 0.970, 0.980, 0.990, 1.000, 1.010];

% Ω adimensional para o eixo X: freq_string/1000 já é Ω (ex: '0900' → 0.900)
% regexprep remove sufixos não-numéricos (ex.: '1030d' → '1030') para que o
% caso de decaimento ('d') não vire NaN e quebre os xlim dos plots.
freq_num = cellfun(@(f) str2double(regexprep(f,'[^\d.]',''))/1000, freq);

% F4: Curva de resposta da superfície livre
%     Eixo Y: ζ/w (%)  — cristas e vales (magnitudes)
%     Eixo X: Ω (adimensional)
% -------------------------------------------------------------------------
plot_curva_resposta(freq_num, media_crista_pct_array, media_vale_pct_array, f1_hz, output_folder);  % F4

% -------------------------------------------------------------------------
% F9: Diagrama de fase
%     Esperado: ~0° para Ω<<1 ; −90° na ressonância ; ~−180° para Ω>>1
% -------------------------------------------------------------------------
plot_diagrama_fase(freq_num, fase_graus_array, output_folder);   % F9

% -------------------------------------------------------------------------
% F10: Curva de resposta do CM
%      Eixo Y: X_hat (%) = semi-amplitude do CM / largura do tanque
% -------------------------------------------------------------------------
plot_curva_cm(freq_num, amplitude_total_cm_pct_array, f1_hz, output_folder);   % F10

% -------------------------------------------------------------------------
% F10-Y: Curva de resposta do CM VERTICAL
%        Eixo Y: Y_hat (%) = semi-amplitude do CM vertical / altura d'água
% -------------------------------------------------------------------------
plot_curva_cm_y(freq_num, amplitude_total_cm_y_pct_array, f1_hz, output_folder);   % F10-Y


% =========================================================================
% BLOCO 6 — SALVAMENTO FINAL DOS DADOS
% Colunas: [Omega, dado]
% =========================================================================
data_cm_pct            = [freq_num', amplitude_total_cm_pct_array];
data_cm_y_pct          = [freq_num', amplitude_total_cm_y_pct_array];
data_media_deslocamento= [freq_num', media_deslocamento_cm_array];
data_media_deslocamento_y = [freq_num', media_deslocamento_cm_y_array];

% Alturas da onda em mm E em % para facilitar comparação
data_media_altura      = [freq_num', media_altura_mm_array, media_altura_pct_array];
data_media_maior_menor = [freq_num', media_maior_amp_mm_array, media_menor_amp_mm_array];
% Amplitudes da superfície em ζ/w (%)
%   col 3: cristas ζ_max/w*100  (positivo)
%   col 4: vales  |ζ_min|/w*100 (positivo)
%   col 5: altura total (crista+vale)/w*100
data_superficie_pct    = [freq_num', media_crista_pct_array, ...
                          media_vale_pct_array, media_altura_pct_array];
data_fase              = [freq_num', fase_graus_array];

save(fullfile(output_folder_dat, "dados_cm_total_percent.dat"),      'data_cm_pct',            '-ascii');
save(fullfile(output_folder_dat, "dados_cm_y_total_percent.dat"),    'data_cm_y_pct',          '-ascii');
save(fullfile(output_folder_dat, "dados_media_deslocamento_cm.dat"), 'data_media_deslocamento', '-ascii');
save(fullfile(output_folder_dat, "dados_media_deslocamento_cm_y.dat"), 'data_media_deslocamento_y', '-ascii');
save(fullfile(output_folder_dat, "dados_media_maior_menor.dat"),     'data_media_maior_menor',  '-ascii');
save(fullfile(output_folder_dat, "dados_media_altura.dat"),          'data_media_altura',       '-ascii');
save(fullfile(output_folder_dat, "dados_superficie_percent.dat"),    'data_superficie_pct',     '-ascii');
save(fullfile(output_folder_dat, "dados_fase.dat"),                  'data_fase',               '-ascii');

fprintf('\n=== Processamento completo. Dados em:\n  %s\n', output_folder_dat);

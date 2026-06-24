function I = realce_dot(rgb, usar, metodo)
%REALCE_DOT  Realça o dot ESCURO sobre fundo creme/magenta para o template
%            matching (normxcorr2). Saída uint8 2D: dot ESCURO, fundo CLARO
%            (mesma polaridade do canal vermelho legado -> drop-in).
%
%   I = realce_dot(rgb)                 % usar=true, metodo='tophat'
%   I = realce_dot(rgb, usar)           % usar=false -> canal vermelho puro (legado)
%   I = realce_dot(rgb, usar, metodo)   % metodo: 'tophat' (default) | 'canal'
%
%   POR QUE NCC NÃO MELHORA COM CONTRASTE LINEAR:
%     normxcorr2 é invariante a ganho/brilho (normaliza média e variância).
%     Então só ajuda algo que mude a SEPARABILIDADE LOCAL do dot ou afie sua
%     borda — é o que esta função faz (projeção de canal + realce não-linear).
%
%   LÓGICA DE COR (dot preto | creme claro | magenta = R alto, G baixo, B alto):
%     base = max(R,B) deixa CREME e MAGENTA claros e o DOT escuro -> o dot se
%     separa do fundo mesmo quando a onda magenta encosta. (Usar G escureceria
%     o magenta, confundindo-o com o dot.)
%
%   REALCE LOCAL ('tophat'): bottom-hat morfológico (imclose - base) isola o
%   blob escuro do fundo lentamente variável; o complemento devolve "dot
%   escuro sobre fundo uniforme claro", com borda mais nítida -> melhor
%   localização sub-pixel.
%
%   IMPORTANTE: o MESMO realce (mesmo 'usar'/'metodo') deve ser aplicado na
%   extração do template e na busca por frame; senão o NCC PIORA. No V12 isso
%   é garantido pelo flag USAR_REALCE_DOT propagado às funções de calibração,
%   e validado no carregamento da calibração (carimbo cal_usar_realce_dot).

    if nargin < 2 || isempty(usar),  usar   = true;     end
    if nargin < 3 || isempty(metodo), metodo = 'tophat'; end

    % --- Canal base ---
    if size(rgb, 3) >= 3
        if ~usar
            I = rgb(:, :, 1);          % LEGADO: canal vermelho puro (drop-in)
            return;
        end
        R = rgb(:, :, 1);
        B = rgb(:, :, 3);
        base = max(R, B);              % creme E magenta claros; dot escuro
    else
        base = rgb(:, :, 1);           % entrada já 2D (gray)
        if ~usar
            I = base;
            return;
        end
    end
    base = im2uint8(base);

    if strcmp(metodo, 'canal')
        I = base;                      % só a projeção de canal (sem realce local)
        return;
    end

    % --- Realce local não-linear (bottom-hat) ---
    % se com raio >= raio do dot (template 25x25 -> raio ~12) para que o
    % imclose "preencha" o dot e estime o fundo claro sem ele.
    se    = strel('disk', 12);
    fundo = imclose(base, se);         % fundo claro com o dot preenchido
    bhat  = fundo - base;              % bottom-hat: claro no dot, ~0 no fundo
    I     = imcomplement(bhat);        % dot ESCURO sobre fundo uniforme claro
end

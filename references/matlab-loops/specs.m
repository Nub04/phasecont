function S = specs()
%SPECS One row per oracle function: name, number of parameters, ranges.
%   Columns of each range are [lo hi]. y has two states. Every function takes (t, y, p).
D = struct('np', 0, 'y', [-5 5; -5 5], 't', [0 3], 'p', zeros(0, 2));
S = struct('name', {}, 'np', {}, 'y', {}, 't', {}, 'p', {});
    function add(name, varargin)
        s = D; s.name = name;
        for q = 1:2:numel(varargin), s.(varargin{q}) = varargin{q+1}; end
        S(end+1) = orderfields(s, {'name','np','y','t','p'}); %#ok<AGROW>
    end
files = dir(fullfile(fileparts(mfilename('fullpath')), 'fns', 'o*.m'));
names = sort(string({files.name}));
for k = 1:numel(names)
    nm = char(extractBefore(names(k), '.m'));
    switch nm(1:3)
        case 'o03', add(nm, 'y', [-8 8; -5 5]);
        case 'o10', add(nm, 'np', 1, 'p', [-0.5 1]);
        case 'o11', add(nm, 'y', [-40 40; -2 2]);
        case 'o23', add(nm, 't', [-3 6]);
        case 'o32', add(nm, 'np', 1, 'p', [0 8]);
        case 'o33', add(nm, 'np', 1, 'p', [0 8]);
        case 'o46', add(nm, 'np', 1, 'p', [0 6]);
        case 'o47', add(nm, 'np', 2, 'p', [0.3 1.2; 0.001 0.5]);
        case 'o38', add(nm, 'y', [-5 5; -2 2]);
        otherwise,  add(nm);
    end
end
end

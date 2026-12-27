// The current settings as code for each package. Only settings that differ from the default are written.
const q = (s) => `'${s}'`, d = (s) => `"${s}"`;
const list = (a, f) => `[${a.map(f).join(', ')}]`;
const fields = (o, name, value) => Object.entries(o).map(([k, v]) => name(k) + value(k, v));
const basic = (quote) => (k, v) => (Array.isArray(v) ? list(v, quote) : typeof v === 'string' ? quote(v) : String(v));
const snake = (k) => k.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`);

export const stacks = {
  JavaScript: (o) => {
    const f = fields(o, (k) => `${k}: `, basic(q));
    return `// npm i mohazab\nimport { Mohazab } from 'mohazab';\n\nconst filter = new Mohazab(${f.length ? `{\n  ${f.join(',\n  ')},\n}` : ''});\nfilter.check(text);\nfilter.censor(text);`;
  },
  Python: (o) => {
    const f = fields(o, (k) => `${snake(k)}=`, (k, v) => (v === true ? 'True' : basic(d)(k, v)));
    return `# pip install mohazab\nfrom mohazab import Mohazab\n\nfilter = Mohazab(${f.length ? `\n    ${f.join(',\n    ')},\n` : ''})\nfilter.check(text)\nfilter.censor(text)`;
  },
  PHP: (o) => {
    const f = fields(o, (k) => `${k}: `, basic(q));
    return `// composer require mohazab/mohazab\nuse Mohazab\\Mohazab;\n\n$filter = new Mohazab(${f.length ? `\n    ${f.join(',\n    ')},\n` : ''});\n$filter->check($text);\n$filter->censor($text);`;
  },
  Dart: (o) => {
    const f = fields(o, (k) => `${k}: `, (k, v) => (k === 'maskStyle' ? `MaskStyle.${v}` : basic(q)(k, v)));
    return `// dart pub add mohazab\nimport 'package:mohazab/mohazab.dart';\n\nfinal filter = Mohazab(${f.length ? `\n  ${f.join(',\n  ')},\n` : ''});\nfilter.check(text);\nfilter.censor(text);`;
  },
  Go: (o) => {
    const f = fields(o, (k) => `${k === 'html' ? 'HTML' : k[0].toUpperCase() + k.slice(1)}: `, (k, v) => (Array.isArray(v) ? `[]string{${v.map(d).join(', ')}}` : basic(d)(k, v)));
    return `// go get github.com/akg418/mohazab/packages/go\nimport mohazab "github.com/akg418/mohazab/packages/go"\n\nfilter, err := mohazab.New(mohazab.Options{${f.length ? `\n\t${f.join(',\n\t')},\n` : ''}})\nfilter.Check(text)\nfilter.Censor(text)`;
  },
};

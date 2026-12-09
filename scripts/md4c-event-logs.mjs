#!/usr/bin/env node
// Records what md4c reports for each document of a fixed corpus into
// Tests/EnrichedMarkdownTests/Fixtures/md4c-event-logs.json. Md4cEventLogTests then checks that
// core/md4c still reports exactly that, through md_parse() and through md_parse_with_openers()
// with and without a callback, so a change to this package's md4c patch cannot change what md4c
// reports to other callers. The logs come from core/md4c at a commit, md4cRevision by default,
// and the fixture names that commit. Record from a newer commit only after an intended change to
// md4c, such as the next sync from upstream, and review the changed logs.
//
//   node scripts/md4c-event-logs.mjs                       # record from md4cRevision
//   node scripts/md4c-event-logs.mjs --revision <commit>   # record from core/md4c at <commit>
//
// Named cases keep their whole log for each flag set, so a failure shows what changed. Generated
// cases keep one 64-bit FNV-1a hash of their logs for all flag sets, to keep the fixture small.
// Width cases are a list item after a paragraph of 0 to 259 `z` bytes, see widthDocument().

import { execFileSync, spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const packageDir = realpathSync(path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'));
const fixture = path.join(packageDir, 'Tests/EnrichedMarkdownTests/Fixtures/md4c-event-logs.json');

// The commit that last synced core/md4c from the shared sources.
export const md4cRevision = 'b5e6da71d9197842b242e4a0096d63d249bf364a';

// CommonMark, the flags the renderer passes by default, the renderer's tables and task lists with
// admonitions and without permissive autolinks, and every extension.
export const flagSets = [0x0, 0x10f4c, 0x90b40, 0xffff0e];

// md4c decides whether a list item is empty by reading the last block header in its block buffer.
// These documents changed nesting when a patch made that header longer.
const emptyItemChecks = [
  ['after 0 bytes, a heading in a list item', 0, '- # hi'],
  ['after 249 bytes, a fence in a list item', 249, '- ~~~\n  a\n  ~~~'],
  ['after 250 bytes, a fence in a list item', 250, '- ~~~\n  a\n  ~~~'],
  ['after 250 bytes, a heading under a paragraph in a list item', 250, '- p\n  # x'],
  ['after 252 bytes, a heading under a paragraph in a list item', 252, '- p\n  # x'],
  ['after 254 bytes, a heading in a list item', 254, '- # hi'],
  ['after 256 bytes, a heading in a list item', 256, '- # hi'],
].map(([name, width, line]) => [
  `empty item check ${name}, then a paragraph in the item`,
  'z'.repeat(width) + '\n\n' + line + '\n\n  next',
]);

const named = [
  ...emptyItemChecks,
  [
    'empty item check in list items, tables and admonitions with lone carriage returns',
    '1. t\r|-|\r\t\r\t\r    code\r> \r> | a |\r- \r> [!TIP]\r|-|\r- x\r|-|\r> - [x] t\r> [!TIP]\r> - [x] t\r> ',
  ],
  ['a table whose header row follows removed reference definitions', 'intro\n\n[r]: /url\n---\n|---|'],
  ['a table after a task checkbox', 'intro\n\n- [x] | new |\n  |---|'],
  ['a table whose header row a task checkbox left empty', 'intro\n\n- [x]\n  |---|'],
  ['sibling list items', '- a\n- b'],
  ['a quote in a list item', '- a\n- > b'],
  ['adjacent fenced code blocks', '~~~\nA\n~~~\n~~~\nB\n~~~'],
  ['a thematic break between lone carriage returns', 'intro\r\r***\r\r[r]: /example'],
  ['a setext heading and a rule with CRLF', 'Title\r\n---\r\n\r\n***'],
  ['a reference definition before a paragraph', '[r]: /url\nBody'],
  ['a reference definition before a setext heading', '[r]: /url\nTitle\n==='],
  ['a reference definition before a setext underline that becomes a table header', '[r]: /url\n---\n|---|'],
  ['a table in a list item in a quote with tabs and CRLF', '> -\t| x |\r\n> \t|-|\r\n> \t| [![](z)](x) |'],
  ['fenced code in nested containers with CRLF', '> > - ~~~\r\n> >   z\r\n> >   ~~~'],
  ['a lazy line with tabs after a quote in a list item', '-\t> alpha\nlazy\tline'],
  ['a rule in a list item in a quote', '> - ***'],
  ['a rule and an HTML block with lone carriage returns', '---\r\r<div>x</div>'],
  ['a linked image in a table cell', '| a |\n|-|\n| [![](x)](/url) |'],
  ['a task item in a quote with a continuation', '> - [x] text\n>\n>   next'],
  ['an admonition', '> [!NOTE]\n> text'],
  ['a footnote whose definition holds a linked image', 'hey[^a]\n\n[^a]: [![](x)](/url)'],
  [
    'every span type in one paragraph',
    '*i* **b** [a](x) ![](i) `code` ++ins++ ~~del~~ $q$ $$qq$$ [[wiki]] _u_ ||hide|| ^up^ ~sub~ ==hi==\0 &amp;  \ntext\n\n<div>x</div>\n\n    code',
  ],
  [
    'every span type in one paragraph with CRLF',
    '*i* **b** [a](x) ![](i) `code` ++ins++ ~~del~~ $q$ $$qq$$ [[wiki]] _u_ ||hide|| ^up^ ~sub~ ==hi==\0 &amp;  \r\ntext\r\n\r\n<div>x</div>\r\n\r\n    code',
  ],
  ['headings, a rule and task items with mixed line ends', '# foo\n## bar\r\n\r---\n\n1) task\n2) [x] ok\n\n<input>\n'],
  ['a lazy line, a heading, a rule, an admonition and an aligned table', 'plain\nlazy\n\n# h\n\n---\n\n> [!NOTE]\n> !!\n\n|A|B|\n|-|:-:|\n|x|y|'],
  ['autolinks, inline HTML, lists and an unclosed fence', '<x@y.de> <sup>x</sup>\n\n1. x\n\n+ y\n\n~~~ zz\n~\n~~~'],
  ['strikethrough', '~~del~~'],
  ['inline HTML', '<i>foo</i>'],
  ['a hard break', 'one  \ntwo'],
  ['a backslash hard break', 'one\\\ntwo'],
  ['a code span', 'before `foo` after'],
  ['subscript and superscript', '~sub~ ^sup^'],
  ['a spoiler', '||spoiler||'],
  ['underline', '_underline_'],
  ['insert', '++insert++'],
  ['highlight', '==mark=='],
  ['a wiki link', '[[wiki]]'],
  ['inline and display math', '$q$ $$r$$'],
  ['a NUL character', 'x\0y'],
  ['a NUL character in a code span', '`a\0b`'],
  ['an empty document', ''],
  ['only blank lines', '   \n\t\n\n'],
  ['a footnote', 'x[^1]\n\n[^1]: note'],
  ['table alignments', '|l|c|r|n|\n|:-|:-:|-:|-|\n|1|2|3|4|'],
  ['a table without outer pipes and with escaped pipes', 'a | b\n--|--\n\\| | `|`'],
  ['an ordered list with a start number', '3. three\n4. four'],
  ['a loose list', '- a\n\n- b'],
  ['entities', '&copy; &#35; &#x22; &bogus;'],
  ['autolinks', '<https://example.com> www.example.com https://x.y/z?q a@b.co'],
  ['a www autolink', 'www.example.com'],
  ['inline HTML between words', 'a <b>bold</b> c'],
  ['HTML blocks', '<!-- c -->\n\n<?php x ?>\n\n<![CDATA[x]]>\n\n<!DOCTYPE html>\n\n<script>\nx\n</script>'],
  ['a fence with an info string', '```swift title\nlet x = 1\n```'],
  ['a fence left open at the end', '```\ncode'],
  ['indented code with a blank line', '    a\n\n    b\n'],
  ['a setext heading of level one', 'T\n==='],
  ['an image with alt text markup and a title', '![alt *em*](src "title")'],
  ['a reference link', '[a][r]\n\n[r]: /u \'T\''],
  ['nested emphasis', '***x*** _a_ __b__'],
  ['tabs before code, a list item and a quote', '\tcode\n-\tx\n>\tq'],
  ['a link with a title and a nested image', '[![i](a "t")](b "u")'],
  ['an empty list item', '-\n  abc'],
  ['a list item opening with a blank line', '-\n\n  abc'],
  ['a list item with a fence', '- ~~~\n  a\n  ~~~\n\n  next'],
  ['a task item whose text is a table header', '- [ ] | a |\n  |---|\n  | b |'],
  ['a rule right after a paragraph', 'para\n***'],
  ['a dash line after a paragraph', 'para\n- - -'],
  ['an image starting a table cell', '| ![a](b) | c |\n|-|-|'],
  ['an admonition with a list', '> [!WARNING]\n> - a\n> - b'],
];

const prefixes = ['', ' ', '   ', '\t', '>', '> ', '> \t', '> > ', '- ', '1. ', '> -\t', ' \t', '- > '];
const separators = ['\n', '\r', '\r\n'];
const groups = [
  ['foo', '  lazy', '', '***'],
  ['| ![](h) |', '|-|', '| [![](r)](x) |'],
  ['~~~a', 'hi', '~~~'],
  ['- a', '- b', '  > x'],
  ['[r]: /url', 'text', '===', ''],
  ['# h', 'text', '---'],
  ['<div>', 'x', '', 'y'],
  ['- [ ] t', '  - [x] u'],
  ['> [!TIP]', '> tip'],
  ['    code', '', '    more'],
  ['a  ', 'b\\', 'c'],
  ['x[^n]', '', '[^n]: note'],
];

const pool = [
  '', ' ', '\t', '\t\t', '> ', '- ', '- x', '1. t', '2. > a', '> [!TIP]', '> - [x] t', '  | [![](x)](u) |', '|-|',
  '### hi', '**', '---', '~~~', '    code', 'lazy\t', '[r]: /u', '![t][r]', '> | a |', '<div>', '`a`', '***',
  'text ==hi== ~~x~~', '[^1]: n', 'a[^1]', '$$', '| a | b |', '|:-|-:|', '=== ', '- [ ]', '>', '1)',
];

// Each width moves the list item to another offset. Offsets end up in md4c's block buffer, and
// a misread buffer shows only at some of them.
export const widthCount = 260;
export const widthLines = [
  '- # hi', '- abc', '- ***', '- p\n  # x', '- p\n  q', '- ~~~\n  a\n  ~~~', '- > a', '-\n  abc', '- [r]: /u',
  '- p\n  q\n  abc',
];

function mulberry32(seed) {
  return () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function generatedDocuments() {
  const documents = [];
  for (const prefix of prefixes) {
    for (const separator of separators) {
      for (const tail of ['', separator]) {
        for (const lines of groups) {
          documents.push(lines.map((line) => prefix + line).join(separator) + tail);
        }
      }
    }
  }
  const random = mulberry32(12);
  const pick = (items) => items[Math.floor(random() * items.length)];
  for (let i = 0; i < 600; i++) {
    const separator = pick(separators);
    const count = 1 + Math.floor(random() * 19);
    const lines = Array.from({ length: count }, () => pick(pool));
    documents.push(lines.join(separator) + pick(['', separator]));
  }
  return documents;
}

export function widthDocument(line, width) {
  return 'z'.repeat(width) + '\n\n' + line + '\n\n  next';
}

export function widthDocuments() {
  return widthLines.flatMap((line) => Array.from({ length: widthCount }, (_, width) => widthDocument(line, width)));
}

export const namedCases = named;

export function fnv1a64(logs) {
  let hash = 0xcbf29ce484222325n;
  for (const byte of Buffer.from(logs.join(''), 'utf8')) {
    hash ^= BigInt(byte);
    hash = (hash * 0x100000001b3n) & 0xffffffffffffffffn;
  }
  return hash.toString(16).padStart(16, '0');
}

export function commit(revision) {
  return execFileSync('git', ['rev-parse', '--verify', `${revision}^{commit}`], { cwd: packageDir, encoding: 'utf8' }).trim();
}

export function md4cSources(revision, outputDir) {
  const md4cDir = path.join(outputDir, 'md4c');
  mkdirSync(md4cDir);
  for (const file of ['md4c.c', 'md4c.h']) {
    writeFileSync(path.join(md4cDir, file), execFileSync('git', ['show', `${revision}:./core/md4c/${file}`], { cwd: packageDir }));
  }
  return md4cDir;
}

export function buildLogger(md4cDir, outputDir) {
  const logger = path.join(outputDir, 'md4c-event-log');
  execFileSync('clang', [
    '-O2', '-w', '-DMD4C_USE_UTF8=1', '-DMD4C_EVENT_LOG_MAIN',
    '-I', md4cDir, '-I', path.join(packageDir, 'Tests/Md4cEventLog/include'),
    path.join(md4cDir, 'md4c.c'), path.join(packageDir, 'Tests/Md4cEventLog/Md4cEventLog.c'),
    '-o', logger,
  ]);
  return logger;
}

export function eventLogs(logger, documents, flags) {
  const input = Buffer.concat(
    documents.map((markdown) => {
      const bytes = Buffer.from(markdown, 'utf8');
      return Buffer.concat([Buffer.from(`${flags} ${bytes.length}\n`), bytes]);
    })
  );
  const run = spawnSync(logger, { input, maxBuffer: 1 << 30 });
  if (run.status !== 0) throw new Error(`${logger} failed: ${run.stderr}`);
  const output = run.stdout;
  const logs = [];
  let offset = 0;
  while (offset < output.length) {
    const newline = output.indexOf(10, offset);
    const length = Number(output.subarray(offset, newline).toString());
    logs.push(output.subarray(newline + 1, newline + 1 + length).toString('utf8'));
    offset = newline + 1 + length;
  }
  if (logs.length !== documents.length) throw new Error(`expected ${documents.length} logs, got ${logs.length}`);
  return logs;
}

function requestedRevision() {
  try {
    return parseArgs({ args: process.argv.slice(2), options: { revision: { type: 'string' } } }).values.revision;
  } catch (error) {
    console.error(`${error.message}. Pass the md4c commit to record from as --revision <commit>.`);
    process.exit(2);
  }
}

function main() {
  const revision = commit(requestedRevision() ?? md4cRevision);
  const temporary = mkdtempSync(path.join(tmpdir(), 'md4c-event-logs-'));
  try {
    const logger = buildLogger(md4cSources(revision, temporary), temporary);
    const generated = generatedDocuments();
    const widths = widthDocuments();
    const namedLogs = flagSets.map((flags) => eventLogs(logger, named.map(([, markdown]) => markdown), flags));
    const generatedLogs = flagSets.map((flags) => eventLogs(logger, generated, flags));
    const widthLogs = flagSets.map((flags) => eventLogs(logger, widths, flags));
    const hash = (logs, index) => fnv1a64(logs.map((set) => set[index]));
    const result = {
      md4cRevision: revision,
      flags: flagSets,
      cases: named.map(([name, markdown], index) => ({
        name,
        markdown,
        logs: flagSets.map((_, set) => namedLogs[set][index]),
      })),
      generated: generated.map((markdown, index) => [markdown, hash(generatedLogs, index)]),
      widths: {
        lines: widthLines,
        count: widthCount,
        hashes: widths.map((_, index) => hash(widthLogs, index)),
      },
    };
    const json = JSON.stringify(result, null, 1)
      .replace(/\[\n\s*("(?:[^"\\]|\\.)*"),\n\s*("[0-9a-f]{16}")\n\s*\]/g, '[$1, $2]');
    writeFileSync(fixture, json + '\n');
    console.log(
      `Recorded ${named.length} named, ${generated.length} generated and ${widths.length} width documents from ${revision}.`
    );
  } finally {
    rmSync(temporary, { recursive: true, force: true });
  }
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main();
}

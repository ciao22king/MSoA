import { readRoots } from '../gui/src/lib/libraries.ts';
import { parsePlugins } from '../gui/src/lib/plugins.ts';
import { fieldIn, fieldValue } from '../gui/src/lib/cliOutput.ts';
let fail = 0;
function eq(got, want, label) {
  const g = JSON.stringify(got), w = JSON.stringify(want);
  if (g === w) console.log('PASS  ' + label);
  else { console.log('FAIL  ' + label + '\n  got:  ' + g + '\n  want: ' + w); fail++; }
}
// A pack folder whose name contains parentheses, as real folders do.
let roots = readRoots('[+] /Users/me/My Packs (2024) (3 framework(s))');
eq(roots[0]?.path, '/Users/me/My Packs (2024)', 'libraries: path keeps its own parentheses');
eq(roots[0]?.count, '3 framework(s)', 'libraries: count is the trailing note');
// fieldIn must agree with fieldValue: the last msoa_field line wins.
const text = '  version' + ' '.repeat(8) + '9.9\n  version' + ' '.repeat(8) + '1.2 (build 240)';
eq(fieldIn(text, 'version'), '1.2 (build 240)', 'cliOutput: fieldIn returns the last value, like fieldValue');
const lines = [{id:1,at:'',stream:'stdout',text:'  version' + ' '.repeat(8) + '9.9'},{id:2,at:'',stream:'stdout',text:'  version' + ' '.repeat(8) + '1.2 (build 240)'}];
eq(fieldValue(lines, 'version'), '1.2 (build 240)', 'cliOutput: fieldValue returns the last value');
// CLI truth (lib/msoa/57-plugins.sh): `IFS=$tab read -r name st cmd` puts the
// rest of the line, tabs included, into the command. So a command containing
// a tab is a valid plugin the CLI will run; the GUI must not reject it.
const tabPlugin = parsePlugins('demo\tpost-translate\tsh -c "echo\tok"');
eq(tabPlugin.problems, [], 'plugins: a tab inside the command is accepted');
eq(tabPlugin.rows[0]?.command, 'sh -c "echo\tok"', 'plugins: command keeps its tab');
eq(tabPlugin.rows[0]?.name, 'demo', 'plugins: name parses with tabbed command');

// A real msoa_field line is two spaces + label padded to 14 columns + one
// space + value (`  %-14s %s`). A line that only starts with the label word —
// e.g. a note whose text is "version reduced to fit" — is not a field line
// and must not be read as one.
const noteLine = [{id:1,at:'',stream:'stdout',text:'  [--] version reduced to fit'}];
eq(fieldValue(noteLine, 'version'), null, 'cliOutput: a note starting with the label is not a field');
const shortPad = [{id:1,at:'',stream:'stdout',text:'  version 9.9'}];
eq(fieldValue(shortPad, 'version'), null, 'cliOutput: an unpadded label line is not a field');
eq(fieldIn('  [--] version reduced to fit', 'version'), null, 'cliOutput: fieldIn also ignores the note line');
// Real field lines still parse, including long labels past 14 columns.
const realLines = [{id:1,at:'',stream:'stdout',text:'  version' + ' '.repeat(8) + '1.2.3'}, {id:2,at:'',stream:'stdout',text:'  already compatible  yes'}];
eq(fieldValue(realLines, 'version'), '1.2.3', 'cliOutput: a padded field still parses');
eq(fieldValue(realLines, 'already compatible'), 'yes', 'cliOutput: a label longer than 14 still parses');
eq(fieldIn('  version' + ' '.repeat(8) + '1.2.3', 'version'), '1.2.3', 'cliOutput: fieldIn still parses a real field');


// useRun.start must refuse a second start while a run is already going:
// every page disables its button, but the hook is the one place all of them
// share, and two overlapping starts leave the first run un-stoppable (its
// events are filtered out by the new run id) while its child keeps going.
import { readFileSync } from 'node:fs';
const runSource = readFileSync(new URL('../gui/src/lib/run.ts', import.meta.url), 'utf8');
eq(/if \(runningRef\.current\) return;/.test(runSource), true, 'run: a second start is refused while one run is active');
eq(/runningRef\.current = true;/.test(runSource), true, 'run: the active flag is set when a run starts');
eq(/runningRef\.current = false;/.test(runSource), true, 'run: the active flag is cleared on done and on failure');

if (fail) process.exit(1);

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
const text = '  version       9.9\n  version       1.2 (build 240)';
eq(fieldIn(text, 'version'), '1.2 (build 240)', 'cliOutput: fieldIn returns the last value, like fieldValue');
const lines = [{id:1,at:'',stream:'stdout',text:'  version       9.9'},{id:2,at:'',stream:'stdout',text:'  version       1.2 (build 240)'}];
eq(fieldValue(lines, 'version'), '1.2 (build 240)', 'cliOutput: fieldValue returns the last value');
// CLI truth (lib/msoa/57-plugins.sh): `IFS=$tab read -r name st cmd` puts the
// rest of the line, tabs included, into the command. So a command containing
// a tab is a valid plugin the CLI will run; the GUI must not reject it.
const tabPlugin = parsePlugins('demo\tpost-translate\tsh -c "echo\tok"');
eq(tabPlugin.problems, [], 'plugins: a tab inside the command is accepted');
eq(tabPlugin.rows[0]?.command, 'sh -c "echo\tok"', 'plugins: command keeps its tab');
eq(tabPlugin.rows[0]?.name, 'demo', 'plugins: name parses with tabbed command');
if (fail) process.exit(1);

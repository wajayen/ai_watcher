import argparse
import json
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
specification = json.loads((ROOT / 'scripts' / 'native_actions.json').read_text(encoding='utf-8'))
actions = specification['actions']
unrestricted_commands = specification['unrestrictedCommands']
groups = ('unrestricted', 'hongguo', 'board', 'source', 'drama', 'downloads', 'downloadDrama', 'chapter')
source_groups = {'hongguo', 'board', 'source', 'drama'}
if not actions or any(
    not action.isidentifier()
    or len(flags) != len(set(flags))
    or not set(flags) <= set(groups)
    or len(source_groups.intersection(flags)) > 1
    or any(flag in flags for flag in ('chapter', 'downloadDrama')) and 'drama' not in flags
    for action, flags in actions.items()
) or any(action not in actions or not all(command.isidentifier() for command in commands)
         for action, commands in unrestricted_commands.items()):
    raise SystemExit('scripts/native_actions.json contains invalid actions or permissions')


def dart_set(prefix, members, suffix):
    inline = prefix + ', '.join(members) + suffix
    if len(inline) <= 80:
        return [inline]
    indent = ' ' * (len(prefix) - len(prefix.lstrip()))
    return [prefix, *[f'{indent}  {member},' for member in members], indent + suffix]


dart = [
    'abstract final class NativeAction {',
    *[f"  static const {action} = '{action}';" for action in actions],
    '  static const values = <String>{',
    *[f'    {action},' for action in actions],
    '  };',
    *[
        line
        for group in groups if group != 'chapter'
        for line in dart_set(f'  static const {group}Actions = <String>{{',
                             [action for action, flags in actions.items() if group in flags], '};')
    ],
    '  static const unrestrictedCommands = <String, Set<String>>{',
    *[
        line for action, commands in unrestricted_commands.items()
        for line in dart_set(f'    {action}: {{', [repr(command) for command in commands], '},')
    ],
    '  };',
    '}',
    '',
]
go = [
    'package core',
    '',
    'var nativeProtocolActions = map[string]struct{}{',
    *[f'\t"{action}": {{}},' for action in actions],
    '}',
    '',
    'var nativeProtocolSourceScope = map[string]string{',
    *[f'\t"{action}": "{scope}",' for action, flags in actions.items()
      for scope in flags if scope in source_groups],
    '}',
    '',
    'var nativeProtocolChapterActions = map[string]bool{',
    *[f'\t"{action}": true,' for action, flags in actions.items() if 'chapter' in flags],
    '}',
    '',
]
parser = argparse.ArgumentParser()
parser.add_argument('--check', action='store_true')
options = parser.parse_args()
outputs = {
    ROOT / 'lib' / 'native_actions.g.dart': '\n'.join(dart),
    ROOT / 'native' / 'core' / 'native_protocol_actions_generated.go': subprocess.run(
        ['gofmt'], input='\n'.join(go), text=True, encoding='utf-8', capture_output=True, check=True,
    ).stdout,
}
for target, expected in outputs.items():
    if options.check:
        if not target.is_file() or target.read_text(encoding='utf-8') != expected:
            raise SystemExit(f'生成檔與規格不一致：{target.relative_to(ROOT)}')
    else:
        target.write_text(expected, encoding='utf-8', newline='\n')

import json
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
actions = json.loads((ROOT / 'scripts' / 'native_actions.json').read_text(encoding='utf-8'))
if not actions or len(actions) != len(set(actions)) or any(not item.isidentifier() for item in actions):
    raise SystemExit('scripts/native_actions.json contains invalid or duplicate actions')

dart = [
    'abstract final class NativeAction {',
    *[f"  static const {action} = '{action}';" for action in actions],
    '  static const values = <String>{',
    *[f'    {action},' for action in actions],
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
]
(ROOT / 'lib' / 'native_actions.g.dart').write_text('\n'.join(dart), encoding='utf-8')
(ROOT / 'native' / 'core' / 'native_protocol_actions_generated.go').write_text('\n'.join(go), encoding='utf-8')

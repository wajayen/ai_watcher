import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path


def generate():
    root = Path(__file__).resolve().parent.parent
    data = json.loads((root / 'scripts/source_registry.json').read_text(encoding='utf-8'))
    if data['schemaVersion'] != 1:
        raise ValueError('Unsupported source registry schema')
    sources = data['sources']
    ids, aliases = set(), {}
    for source in sources:
        identifier = source['id']
        if not isinstance(identifier, str) or not re.fullmatch(r'[a-z0-9][a-z0-9-]*', identifier):
            raise ValueError('Invalid source id')
        if not isinstance(source.get('name'), str) or not source['name'].strip() or not isinstance(source.get('description'), str) or not isinstance(source.get('entryName'), str):
            raise ValueError('Invalid source metadata: ' + identifier)
        if source.get('group') != identifier and source.get('group') not in data['groups']:
            raise ValueError('Invalid source group: ' + identifier)
        if not isinstance(source.get('catalogPausedReason', ''), str):
            raise ValueError('Invalid catalog pause reason: ' + identifier)
        if not isinstance(source.get('aliases'), list) or any(not isinstance(alias, str) for alias in source['aliases']):
            raise ValueError('Invalid source aliases: ' + identifier)
        if identifier in ids or source['status'] not in {'active', 'experimental', 'retired'}:
            raise ValueError('Invalid source: ' + identifier)
        ids.add(identifier)
        for alias in [identifier, *source['aliases']]:
            if alias != alias.strip().lower() or aliases.get(alias, identifier) != identifier:
                raise ValueError('Invalid alias: ' + alias)
            aliases[alias] = identifier
    if len(set(data['orderedGroups'])) != len(data['orderedGroups']) or any(
        group not in data['groups'] for group in data['orderedGroups']
    ):
        raise ValueError('Invalid group order')
    quote = lambda value: json.dumps(value, ensure_ascii=False)
    fingerprint = hashlib.sha256(json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode('utf-8')).hexdigest()
    dart = ["// dart format off", "part of 'models.dart';", 'const sourceRegistryKnown = <SourceSite>[']
    for source in sources:
        if source['status'] != 'retired':
            dart.append('  SourceSite(' + ', '.join(quote(source[key]) for key in ['id', 'name', 'description']) + '),')
    dart += ['];', 'const sourceRegistryActive = <SourceSite>[']
    for source in sources:
        if source['status'] == 'active':
            dart.append('  SourceSite(' + ', '.join(quote(source[key]) for key in ['id', 'name', 'description']) + '),')
    dart += ['];', 'const sourceRegistryFingerprint = ' + quote(fingerprint) + ';']
    for name, values in [
        ('Groups', {s['id']: s['group'] for s in sources}),
        ('Entries', {s['id']: s['entryName'] for s in sources}),
        ('Status', {s['id']: s['status'] for s in sources}),
        ('CatalogPausedReasons', {s['id']: s['catalogPausedReason'] for s in sources if s.get('catalogPausedReason')}),
        ('GroupNames', data['groups']),
    ]:
        dart += ['const sourceRegistry' + name + ' = <String, String>{']
        dart += ['  ' + quote(k) + ': ' + quote(v) + ',' for k, v in values.items()]
        dart += ['};']
    dart += ['const sourceRegistryRetired = <String>{' + ', '.join(quote(s['id']) for s in sources if s['status'] == 'retired') + '};']
    dart += ['const sourceRegistryOrder = <String>[' + ', '.join(map(quote, data['orderedGroups'])) + '];']
    go = ['package core', 'const nativeSourceRegistryFingerprint = ' + quote(fingerprint), 'var nativeSourceRegistryStatus = map[string]string{']
    go += [quote(s['id']) + ': ' + quote(s['status']) + ',' for s in sources]
    go += ['}', 'var nativeSourceRegistryAliases = map[string]string{']
    go += [quote(k) + ': ' + quote(v) + ',' for k, v in aliases.items()]
    go += ['}']
    formatted = subprocess.run(['gofmt'], input='\n'.join(go) + '\n', text=True, encoding='utf-8', capture_output=True, check=True).stdout
    return root, {'lib/source_registry.g.dart': '\n'.join(dart) + '\n', 'native/core/source_registry_generated.go': formatted}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    root, files = generate()
    for relative, content in files.items():
        path = root / relative
        if args.check:
            if not path.exists() or path.read_text(encoding='utf-8') != content:
                raise SystemExit('Regenerate source registry: ' + relative)
        else:
            path.write_text(content, encoding='utf-8', newline='\n')


if __name__ == '__main__':
    main()

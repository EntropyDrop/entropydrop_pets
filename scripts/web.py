"""Validate the versioned offline bundle before packaging any platform."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def verify(folder):
    data = json.loads((folder / 'manifest.json').read_text(encoding='utf-8'))
    if data.get('version') != 1 or set(data['species']) != {'dog', 'cat'}:
        raise ValueError('Unsupported bridge or species')
    for catalog in data['species'].values():
        if not catalog['motions'] or not all(p['id'] and p['name'] for p in catalog['presets']):
            raise ValueError('Incomplete preset data')
    files = data['files']
    found = set()
    for f in folder.rglob('*'):
        if f.is_symlink():
            raise ValueError('Unexpected symlink')
        if f.is_file() and f != folder / 'manifest.json':
            key = f.relative_to(folder).as_posix()
            if not (key in ('editor.html', 'pet.html') or key.startswith('assets/')):
                raise ValueError('Unexpected resource ' + key)
            if hashlib.sha256(f.read_bytes()).hexdigest() != files.get(key):
                raise ValueError('Unverified resource ' + key)
            found.add(key)
    if found != set(files) or not {'editor.html', 'pet.html'} <= found:
        raise ValueError('Missing resources')
    return data


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('dest', nargs='?', type=Path)
    parser.add_argument('--check', type=Path)
    args = parser.parse_args()
    if args.check:
        verify(args.check)
        return
    if not args.dest:
        parser.error('Provide an empty output path or --check DIR')
    if os.environ.get('PET_WEB_DIR'):
        source = Path(os.environ['PET_WEB_DIR']).resolve()
    else:
        frontend = Path(os.environ.get('PET_FRONTEND', ROOT.parent / 'entropydrop_frontend')).resolve()
        subprocess.run(['npm.cmd' if os.name == 'nt' else 'npm', 'run', 'build:pet-native'],
                       cwd=frontend, stdout=sys.stderr, check=True)
        source = frontend / 'apps/pet-native/dist'
    verify(source)
    shutil.copytree(source, args.dest)
    data = verify(args.dest)
    digest = hashlib.sha256((args.dest / 'manifest.json').read_bytes()).hexdigest()[:10]
    print(digest, sum(len(k['motions']) for k in data['species'].values()),
          sum(len(k['presets']) for k in data['species'].values()))


if __name__ == '__main__':
    main()

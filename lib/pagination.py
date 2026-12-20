"""Vendor the SDK's M7 catalog pager without replacing plugin files."""

import argparse
from pathlib import Path
import shutil
import sys


class DestinationRefusal(Exception):
    """A destination cannot be used without risking an overwrite or escape."""


def main():
    parser = argparse.ArgumentParser(prog='mdev pagination', description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--custom-view', action='store_true', help='copy only the JS and GLW demand include')
    modes.add_argument('--demo', action='store_true', help='create the standalone offline catalog in an empty directory')
    parser.add_argument('directory', type=Path, help='destination plugin directory')
    args = parser.parse_args()
    root = args.directory
    source = Path(__file__).resolve().with_name('pagination')
    names = ['lib/pagination.js', 'views/catalog_demand.view']
    if not args.custom_view:
        names.extend(['views/grid_video_switcher.view', 'views/catalog_grid.view'])
        names.extend('views/grid_video_content_' + style + '.view'
                     for style in ('default', 'minimal', 'optimal', 'netflix'))
    if args.demo:
        if root.exists() and any(root.iterdir()):
            raise DestinationRefusal('--demo requires a new or empty directory')
        names.extend(['demo/main.js', 'demo/plugin.json'])

    files = []
    for name in names:
        src = source / name
        dst = root / (src.name if name.startswith('demo/') else name)
        if not src.is_file():
            raise DestinationRefusal(f'missing SDK template: {src}; run install.sh again')
        if (dst.parent != root and dst.parent.is_symlink()) or (dst.parent.exists() and not dst.parent.is_dir()):
            raise DestinationRefusal(f'expected a real directory: {dst.parent}')
        if dst.exists() or dst.is_symlink():
            raise DestinationRefusal(f'refusing to replace {dst}; generate into a new directory and compare')
        files.append((src, dst))

    for src, dst in files:
        dst.parent.mkdir(parents=True, exist_ok=True)
        with src.open('rb') as original, dst.open('xb') as copy:
            shutil.copyfileobj(original, copy)
        print(dst)


if __name__ == '__main__':
    try:
        main()
    except (DestinationRefusal, OSError) as error:
        sys.exit(f'mdev pagination: {error}')

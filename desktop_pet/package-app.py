"""Install an already verified bundle on the same APFS volume.

Archive replaced paths before the build stage is cleaned up. Only the app in
build/ is an actual bundle. A relative link provides a shortcut in desktop_pet/.
"""
import ctypes
import datetime
import fcntl
import os
from pathlib import Path
import plistlib
import sys

APP = 'EntropyDropPets.app'
RENAME_SWAP = 2
rename_swap = ctypes.CDLL(None, use_errno=True).renamex_np
rename_swap.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
rename_swap.restype = ctypes.c_int


def swap(a, b):
    if rename_swap(os.fsencode(a), os.fsencode(b), RENAME_SWAP):
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code), str(b))


def stamp(app, revision, actions, breeds):
    info = app / 'Contents/Info.plist'
    with info.open('rb') as stream:
        plist = plistlib.load(stream)
    plist.update(EntropyDropPetsRevision=revision, EntropyDropPetsActions=int(actions), EntropyDropPetsPresets=int(breeds))
    with info.open('wb') as stream:
        plistlib.dump(plist, stream)


def install(stage):
    build = stage.parent
    root = build.parent
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%S.%fZ')
    archive = build / 'archive' / stamp
    archive.mkdir(parents=True)
    (stage / 'link').symlink_to(Path('build') / APP, target_is_directory=True)
    jobs = [(stage / APP, build / APP, 'previous.app'),
            (stage / 'web', build / 'web', 'web')]
    alias = root / APP
    if not alias.is_symlink() or os.readlink(alias) != 'build/' + APP:
        jobs.append((stage / 'link', alias, 'legacy.app'))

    installed = []
    try:
        for new, live, old in jobs:
            if os.path.lexists(live):
                swap(new, live)
                installed.append((new, live, archive / old))
            else:
                os.rename(new, live)
                installed.append((new, live, None))
    except BaseException:
        for new, live, old in reversed(installed):
            if old:
                swap(new, live)
            else:
                os.rename(live, new)
        raise
    for new, _, old in installed:
        if old:
            os.rename(new, old)
    if not any(archive.iterdir()):
        archive.rmdir()
    else:
        print('Previous files saved in', archive)


if __name__ == '__main__':
    command, target, *args = sys.argv[1:]
    if command == 'stamp':
        stamp(Path(target), *args)
    elif command == 'install':
        directory = Path(target).resolve()
        with (directory.parent / '.packaging.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            install(directory)
    else:
        raise ValueError(command)

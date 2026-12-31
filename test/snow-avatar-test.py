#!/usr/bin/env python3
"""Exercise the factory Snow avatar with Firn's first-boot home copy rule."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
SKEL = Path('etc/skel')
SNOW = ROOT / 'shared/snow/tree'


def check(root, desktop_base):
    skel = root / SKEL
    if desktop_base:
        subprocess.run(['dpkg-deb', '--extract', desktop_base, root], check=True)
    else:
        skel.mkdir(parents=True)
        (skel / '.face').write_bytes(b'Debian factory avatar')
        (skel / '.face.icon').symlink_to('.face')
    stock = (skel / '.face').read_bytes()
    assert (skel / '.face.icon').readlink() == Path('.face')

    # Read the actual Snow skeleton overlay. It must carry a regular file,
    # so a user's copy does not remain coupled to an image file after updates.
    assert 'ExtraTrees=%D/shared/snow/tree' in (
        ROOT / 'shared/composition/snow/mkosi.conf'
    ).read_text().splitlines()
    for product in ('snow', 'snowfield'):
        assert 'Include=%D/shared/composition/snow/mkosi.conf' in (
            ROOT / f'mkosi.profiles/{product}/mkosi.conf'
        ).read_text().splitlines()
    face = SNOW / SKEL / '.face'
    assert face.is_file() and not face.is_symlink()
    assert not (SNOW / SKEL / '.face.icon').is_symlink()
    assert not (SNOW / SKEL / '.face.icon').exists()
    svg = ET.parse(face).getroot()
    assert svg.tag == '{http://www.w3.org/2000/svg}svg'
    assert svg.findtext('{http://www.w3.org/2000/svg}title') == 'Snow snowflake'
    shutil.copytree(SNOW / SKEL, skel, dirs_exist_ok=True, symlinks=True)
    assert (skel / '.face').read_bytes() == face.read_bytes() != stock

    homes = root / 'var/home'
    old = homes / 'existing'
    old.mkdir(parents=True)
    (old / '.face').write_bytes(stock)
    (old / '.face.icon').symlink_to('.face')
    (homes / 'no-avatar').mkdir()
    (homes / 'no-avatar/.profile').write_text('# existing home without an avatar\n')
    tmpfiles = root / 'etc/tmpfiles.d'
    tmpfiles.mkdir(exist_ok=True)
    # Match Firn's C rule; omit UID/GID to exercise it without root.
    (tmpfiles / 'firn-home-test.conf').write_text(''.join(
        f'C /var/home/{name} 0700 - - - /etc/skel\n'
        for name in ('existing', 'no-avatar', 'new')
    ))
    subprocess.run(['systemd-tmpfiles', f'--root={root}', '--create', 'firn-home-test.conf'], check=True)
    new = homes / 'new'
    assert (new / '.face').is_file() and not (new / '.face').is_symlink()
    assert (new / '.face.icon').readlink() == Path('.face')
    assert (new / '.face.icon').read_bytes() == face.read_bytes()
    assert (old / '.face.icon').read_bytes() == stock
    assert not (homes / 'no-avatar/.face').exists()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--desktop-base-deb', action='append', type=Path,
                        help='use a Debian desktop-base package instead of the stock fixture')
    args = parser.parse_args()
    for package in args.desktop_base_deb or [None]:
        with tempfile.TemporaryDirectory(prefix='snow-avatar-') as tmp:
            check(Path(tmp), package)
        print(f'PASS: Snow copies the snowflake only into a new home ({package or "fixture"})')


if __name__ == '__main__':
    main()

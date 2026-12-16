"""videoSport: writes SOURCES.md of a libmpv Linux/macOS release from the components-<plat>.tsv files that build.sh
leaves next to the source archives (one row per component and platform), with the SHA-256 of every source asset.

Usage: python3 sources_md.py <dir with src-*.tar.gz, components-*.tsv, recipe-commit.txt> <tag> <repository> <run url>
"""
import hashlib
import pathlib
import sys


def main() -> None:
    folder, tag, repository, run_url = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
    rows: dict[str, dict] = {}
    for tsv in sorted(folder.glob("components-*.tsv")):
        plat = tsv.stem.removeprefix("components-")
        for line in tsv.read_text().splitlines():
            name, url, ref, commit, licence, asset, subs = (line.split("\t") + [""] * 7)[:7]
            row = rows.setdefault(name, dict(url=url, ref=ref, commit=commit, licence=licence, asset=asset,
                                             subs=subs, plats=[]))
            if row["commit"] != commit:
                raise SystemExit(f"{name}: different commits between platforms ({row['commit']} / {commit})")
            row["plats"].append(plat)
    recipe = (folder / "recipe-commit.txt").read_text().split()[-1]
    out = [
        f"# Corresponding source - videoSport libmpv for Linux and macOS (release {tag})",
        "",
        f"Built by {run_url} from the recipe https://github.com/{repository} at commit `{recipe}` (branch",
        "`videosport-lgpl`, directory `videosport-libmpv-unix/`; archive `src-recipe-videosport-libmpv-unix-*.tar.gz`).",
        "mpv (-Dgpl=false) and the FFmpeg built inside it (without --enable-gpl/--enable-version3/--enable-nonfree)",
        "are LGPL-2.1-or-later. mpv, FFmpeg and the libraries shared with Windows are the same commits as the Windows",
        "libmpv-2.dll (release videosport-lgpl-543a8c2c59-20261116).",
        "",
        "Each archive holds the component's tree at the pinned commit (without .git), submodules included.",
        "Dynamic system libraries are not included (glibc, libstdc++, zlib, libEGL, ALSA, PulseAudio, fontconfig,",
        "freetype on Linux; macOS frameworks and /usr/lib on macOS): see TOOLCHAIN.txt in each package.",
        "",
        "| Component | Repository | Branch / tag | Commit | Licence | Platforms | Source asset |",
        "|---|---|---|---|---|---|---|",
    ]
    for name, row in rows.items():
        label = name + (f" (with submodules {row['subs']})" if row["subs"] else "")
        out.append(f"| {label} | {row['url']} | {row['ref']} | `{row['commit']}` | {row['licence']} | "
                   f"{', '.join(sorted(row['plats']))} | {row['asset']} |")
    out += ["", "## SHA-256 of the source assets", "```"]
    for asset in sorted(folder.glob("src-*.tar.gz")):
        out.append(f"{hashlib.sha256(asset.read_bytes()).hexdigest()}  {asset.name}")
    out.append("```")
    (folder / "SOURCES.md").write_text("\n".join(out) + "\n")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""生成した IPA に自作104種目のアニメーション素材（312点）がそろって入っているかを確かめる（段階9）。

- catalog.csv の全カタログIDについて <ID>.mp4 / <ID>.jpg / <ID>_thumb.jpg が FitLog.app にあること
- それ以外のアニメーション素材が混ざっていないこと
- IPA 内の各ファイルが、リポジトリの FitLog/Resources/Animations の同名ファイルと同じ内容であること
使い方: python3 scripts/verify_ipa_animations.py FitLog-unsigned.ipa
"""
import csv, hashlib, os, re, sys, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "FitLog", "Resources", "Animations")
CATALOG = os.path.join(ROOT, "FitLog", "Resources", "catalog.csv")
NAME = re.compile(r"^E[0-9]{3}(_thumb)?\.(mp4|jpg)$")


def main(ipa: str) -> int:
    with open(CATALOG, encoding="utf-8") as f:
        ids = [row["id"] for row in csv.DictReader(f)]
    expected = sorted(f"{i}{s}" for i in ids for s in (".mp4", ".jpg", "_thumb.jpg"))
    found = {}
    with zipfile.ZipFile(ipa) as z:
        for info in z.infolist():
            parts = info.filename.split("/")
            if len(parts) < 3 or parts[0] != "Payload" or parts[1] != "FitLog.app":
                continue
            name = parts[-1]
            if NAME.match(name):
                if name in found:
                    print(f"重複: {name}")
                    return 1
                found[name] = hashlib.sha256(z.read(info)).hexdigest()
    errors = []
    if len(ids) != 104:
        errors.append(f"カタログの種目数が104ではない: {len(ids)}")
    missing = sorted(set(expected) - set(found))
    extra = sorted(set(found) - set(expected))
    if missing:
        errors.append(f"IPA にない素材 {len(missing)}点: {missing[:10]}")
    if extra:
        errors.append(f"カタログにない素材 {len(extra)}点: {extra[:10]}")
    for name in expected:
        if name not in found:
            continue
        with open(os.path.join(SRC, name), "rb") as f:
            if hashlib.sha256(f.read()).hexdigest() != found[name]:
                errors.append(f"内容がリポジトリと違う: {name}")
    if errors:
        print("\n".join(errors))
        return 1
    print(f"IPA のアニメーション素材: {len(found)}点（動画・静止画・サムネイル各104点）すべてカタログと一致")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))

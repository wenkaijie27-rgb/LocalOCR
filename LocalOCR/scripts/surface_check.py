#!/usr/bin/env python3
"""变更波及面检查：功能有没有同步到菜单栏、状态栏、快捷键、设置搜索、备份、引导和文档。

  surface_check.py             列出所有缺口（已登记的和新增的）
  surface_check.py --check     只要有新增缺口就失败（退出码 1），给构建脚本、CI 和 hook 用
  surface_check.py --init      第一次接入时，把现有缺口登记成基线（已有基线时拒绝）
  surface_check.py --update    去掉基线里已经修好的缺口；只减不增，不会把新缺口盖过去
  surface_check.py --accept 编号 --reason "理由"   经用户同意，把一个新缺口留到以后修

所有规则都在 surface_map.json，脚本本身不含任何 App 的内容，换一个 App 只换这份 JSON。
选项：--map 指定配置文件；--root 指定仓库根目录（默认是配置文件里 root 相对配置文件的位置）。

它只能证明「代码里有这个入口」，不能证明入口好用、好看；那部分要靠规范第三节的实机核对。
"""
from __future__ import annotations

import argparse
import glob
import json
import re
import sys
from pathlib import Path


class ConfigError(Exception):
    pass


def strip_comments(text: str) -> str:
    """去掉整行 // 注释，避免注释里的字被当成入口。"""
    return "\n".join(l for l in text.split("\n") if not l.lstrip().startswith("//"))


class Repo:
    def __init__(self, root: Path):
        self.root = root

    def read(self, spec: dict | str) -> str:
        """spec 是路径通配，或 {files, after, until}：只看 after 之后、until 之前的部分。"""
        if isinstance(spec, str):
            spec = {"files": [spec]}
        parts = []
        for pattern in spec["files"]:
            paths = sorted(glob.glob(str(self.root / pattern), recursive=True))
            if not paths:
                raise ConfigError(f"找不到文件：{pattern}（文件改名了就更新 surface_map.json）")
            for p in paths:
                text = Path(p).read_text(encoding="utf-8")
                if spec.get("after"):
                    if spec["after"] not in text:
                        raise ConfigError(f"{pattern} 里找不到起点「{spec['after']}」")
                    text = text.split(spec["after"], 1)[1]
                if spec.get("until"):
                    if spec["until"] not in text:
                        raise ConfigError(f"{pattern} 里找不到终点「{spec['until']}」")
                    text = text.split(spec["until"], 1)[0]
                parts.append(strip_comments(text) if p.endswith(".swift") else text)
        return "\n".join(parts)


def names(repo: Repo, source: dict) -> list[str]:
    """用 pattern 的第一个分组取出一组名字（枚举项、设置键、卡片标题……）。"""
    found = re.findall(source["pattern"], repo.read(source), re.M)
    out = [f if isinstance(f, str) else f[0] for f in found]
    if not out:
        raise ConfigError(f"一个名字都没取到，pattern 可能过时了：{source['pattern']}")
    return list(dict.fromkeys(out))


def check(repo: Repo, cfg: dict) -> list[tuple[str, str]]:
    """返回 (编号, 说明)。编号稳定，用来和基线对比。"""
    gaps: list[tuple[str, str]] = []
    surfaces = cfg["surfaces"]
    texts = {k: repo.read(v) for k, v in surfaces.items()}

    # 1. 功能 × 入口：每一格要么是能在代码里找到的入口，要么是「不适用：理由」
    for feature in cfg["features"]:
        for key, surface in surfaces.items():
            cell = feature["on"].get(key)
            gid = f"feature:{feature['id']}:{key}"
            if cell is None:
                gaps.append((gid, f"{feature['name']} × {surface['name']}：没有登记（写入口，或写不适用的理由）"))
            elif cell.startswith("不适用"):
                if len(cell.split("：", 1)[-1].strip()) < 2 or "：" not in cell:
                    gaps.append((gid, f"{feature['name']} × {surface['name']}：写了不适用，但没有理由"))
            elif not re.search(cell, texts[key]):
                gaps.append((gid, f"{feature['name']} × {surface['name']}：代码里没有这个入口"))

    # 2. 代码里新增的枚举项（快捷键动作、弹窗组件、窗口……）必须归到某个功能
    claimed = {c for f in cfg["features"] for c in f.get("claims", [])}
    for group in cfg.get("enumerations", []):
        for name in names(repo, group):
            if f"{group['id']}.{name}" not in claimed and name not in group.get("ignore", {}):
                gaps.append((f"enum:{group['id']}:{name}", f"{group['name']}「{name}」没有归到任何功能，说明新功能没走核查"))

    # 3. 两份名单要对得上（设置项 ↔ 备份、设置卡片 ↔ 设置搜索……）
    for pair in cfg.get("pairs", []):
        target = repo.read(pair["must_appear_in"])
        for name in names(repo, pair["each"]):
            if name in pair.get("ignore", {}):
                continue
            if not re.search(pair.get("as", r"\b{name}\b").replace("{name}", re.escape(name)), target):
                gaps.append((f"pair:{pair['id']}:{name}", f"{pair['name']}：{name}"))

    # 4. 单条规则：必须有 / 不许有
    for rule in cfg.get("rules", []):
        hits = len(re.findall(rule.get("must") or rule["must_not"], repo.read(rule), re.M))
        if (rule.get("must") and not hits) or (rule.get("must_not") and hits):
            gaps.append((f"rule:{rule['id']}", rule["message"]))
    return gaps


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", default=str(Path(__file__).resolve().parent / "surface_map.json"))
    ap.add_argument("--root")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--init", action="store_true")
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--accept", metavar="编号")
    ap.add_argument("--reason", default="")
    args = ap.parse_args(argv)

    map_path = Path(args.map).resolve()
    cfg = json.loads(map_path.read_text(encoding="utf-8"))
    root = Path(args.root) if args.root else map_path.parent / cfg.get("root", ".")
    baseline_path = map_path.with_name(map_path.stem + "_baseline.json")
    known: dict[str, str] = json.loads(baseline_path.read_text(encoding="utf-8")) if baseline_path.exists() else {}

    try:
        gaps = check(Repo(root), cfg)
    except ConfigError as e:
        print(f"配置过时：{e}", file=sys.stderr)
        return 2

    ids = {g for g, _ in gaps}

    def save(entries: dict[str, str]) -> None:
        baseline_path.write_text(json.dumps(entries, ensure_ascii=False, indent=1, sort_keys=True) + "\n", encoding="utf-8")

    if args.init:
        if baseline_path.exists():
            print("已经有基线了。新缺口请修掉，或用 --accept 逐个登记。", file=sys.stderr)
            return 2
        save({g: "接入检查时就有" for g in ids})
        print(f"基线已建立：{len(ids)} 个已知缺口")
        return 0
    if args.accept:
        if args.accept not in ids or not args.reason.strip():
            print("--accept 要给出现有缺口的编号，并用 --reason 写明理由", file=sys.stderr)
            return 2
        save({**known, args.accept: args.reason.strip()})
        print(f"已登记：{args.accept}")
        return 0
    if args.update:
        save({g: r for g, r in known.items() if g in ids})
        print(f"基线已收紧：去掉 {len(set(known) - ids)} 个，还剩 {len(set(known) & ids)} 个")
        return 0

    new = [(g, m) for g, m in gaps if g not in known]
    for title, rows in (("新增缺口", new), ("已登记、还没修的缺口", [x for x in gaps if x[0] in known])):
        if rows and not (args.check and rows is not new):
            print(f"\n{title}（{len(rows)}）")
            for gid, message in rows:
                print(f"  - {message}   [{gid}]")
    fixed = set(known) - ids
    print(f"\n合计 {len(gaps)} 个缺口，其中新增 {len(new)} 个；基线里有 {len(fixed)} 个已经修好" + ("，请运行 --update 收紧基线" if fixed else ""))
    return 1 if args.check and new else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

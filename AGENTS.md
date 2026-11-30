# AGENTS.md · sunshine-lan-streaming 项目规则

> 📌 **文档基线**：2026-12-01（`95b9fd0`）—— v0.9.0 补齐音频出口：虚拟声卡随包分发 + `global_prep_cmd` 切默认设备；基线 36 项 → 40 项
> **更新文档后请更新此行**（日期 + 新 commit hash），并在 CHANGELOG 追加版本

本仓库是 sunshine-lan-streaming 的知识库。回答相关问题前先读这份，再读 [docs/index.md](docs/index.md)。

## 内容范围

- **收**：可复用的判断、可复现的步骤、踩过的坑（一坑一篇）
- **不收**：一次性流水账、只有结论没有依据的断言、能从代码里直接读出来的说明

## 组织约定

- 一个主题一页，页面之间用 `related` / `depends-on` 建立关系，**不做目录式大文件**
- 概念只在一处定义（`defines`），其他地方链接，不复制
- 新页从 [docs/_template.md](docs/_template.md) 复制，`status: draft` 起步
- 一次性分析/复盘用 `kind: report` + `status: archived`，不参与过期判定

## 写作约定

- 标题写「判断」，不写「关于 X」——读者扫标题就知道这页主张什么
- 每条结论后面跟**怎么验证**；不能验证的写清限制
- 报错原文、命令、参数一律放进行内代码，方便检索
- 引用外部资料必须给链接，并注明是哪个版本

## 文件编码（踩过坑，别改）

- **`.cmd` / `.bat` 一律纯 ASCII + CRLF**。cmd 在 GBK 代码页下按字节读脚本，UTF-8 中文会变成乱码，而只有 `LF` 换行时 `@echo off` 之后的行会被错误拼接——表现是"命令跑到一半断在半句"。需要中文提示就把提示写进相邻的 `.ps1` 或 `使用说明.txt`，别写进 bat。
- **`.ps1` 一律 UTF-8 带 BOM + CRLF**。PS 5.1 对无 BOM 的 UTF-8 按 ANSI 解析，脚本里的中文注释和中文字符串会乱码；`Install.ps1` 生成 bat 时也照此用无 BOM 纯 ASCII 写入。
- `.md` 用 UTF-8 无 BOM 即可。

## 常用命令

```bash
python tools/repo-kit/check_repo.py --root .
python tools/repo-kit/generate.py --root . --check
pwsh tools/update-repo-kit.ps1 -Check
python -m pip install -r requirements.txt   # 文档检查依赖
```

## 当前规模

- 页面：32（critical=17）
- 按 type：explanation=12, how-to=5, reference=15
- 词表版本：2.9.1

## 边界

- 机器层只保结构、链接、生成物与新鲜度；**内容对不对靠人审**。
- 不追求「写得多」，追求「下次能直接照着做」。

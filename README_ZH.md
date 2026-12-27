# Yohaku

简体中文 | [English](README.md)

一款极简、轻量、离线优先、数据自主的个人 Android 本地电子书阅读器。

<p align="center">
  <a href="docs/yohaku-preview.webp"><img src="docs/yohaku-preview.webp" width="540" alt="Yohaku 九宫格预览：窗格、图文、无封面列表、书籍详情、统计、设置、卡片选项、月度与年度卡片"></a>
</p>

<p align="center"><sub>示例书库与阅读记录 · 点击查看大图</sub></p>

## 核心特性

- **完全离线、纯本地运行**：Release 构建零 `INTERNET` 权限，无账号、无云同步、无遥测，开启飞行模式即可完成导入、阅读、统计、生成总结卡片、导出与分享。
- **成熟本地阅读引擎**：支持 **EPUB**、**TXT**（自动编码检测）、**ZIP** 及 **MOBI/AZW3** 本地导入阅读，提供横排/竖排/连续滚动、注音与插图、书签与划线笔记、OpenCC 简繁显示转换及离线词典。
- **克制的纸质排版与配色**：提供暖白纸张浅色（`#FAF9F6`）与柔和墨黑深色（`#171819`）两套主题（支持跟随系统），以留白、字体与细分割线组织信息层级。
- **内置字体系统（SIL OFL 1.1）**：
  - **Kalam**：英文一级标题（`Library` / `Statistics` / `Settings`）；
  - **Monaspace Xenon**：阅读时长、进度百分比、日期与统计数字，等宽对齐；
  - **文楷精简版**：基于 LXGW WenKai GB Screen，保留 GB 2312、常用繁体、假名和界面用字。其他字由系统字体补足；需要统一生僻字字形时可导入完整字体。
- **完全自主的数据控制**：
  - **原文件导出与分享**：导入时默认保存应用内受管副本并执行 SHA-256 去重检测，随时可通过系统文件选择器或分享面板逐字节导出/分享原始 EPUB / TXT 文件。
  - **可自由修正的阅读记录与年度热力图**：提供 GitHub 风格年度热力图（支持切换年份、点击查看与编辑当日记录），支持手动补录、修改日期/起止时间/时长、删除会话与重读记录。
  - **本地个人资料与月度/年度总结卡片**：支持纯本地自定义昵称与头像，一键导出高清月度与年度阅读总结卡片图片。
  - **版本化 JSON / ZIP 数据迁移**：支持本地导出或通过系统分享（如直接发送至微信）阅读记录 JSON，以及包含原文件的完整 ZIP 备份与幂等合并恢复。格式规范见 [docs/DATA_FORMAT.md](docs/DATA_FORMAT.md)。

## 页面结构

三个简洁的一级页面 + 全屏阅读器：

1. **Library（书库）**：可切换封面窗格、图文和无封面列表，自动记住上次选择。支持按书名、作者或原文件名搜索，按阅读状态筛选和排序，批量导入、导出与分享原文件。
2. **Statistics（统计）**：年度热力图上方展示本月读完的书。长按「本月读完」、月卡或年卡中的书籍，可删除该书所有月份的阅读记录和进度，即使书已移出书库。仍在书库的书还可直接阅读或编辑信息。月卡和年卡可分别选择读完、在读封面，调整或隐藏阅读时长排行榜，年卡还可按月分组。
3. **Settings（设置）**：扁平分组列表（个人资料、外观、阅读默认参数、书库管理、数据导入导出、关于与开源许可）。

## 本地构建

环境要求：Flutter SDK（`>= 3.50`，Dart `^3.11.3`）、JDK 21、Android SDK（`compileSdk 36`）。

```bash
flutter pub get
dart format --output=none --set-exit-if-changed lib/app test
flutter analyze --no-fatal-infos
flutter test
./release.sh arm64
```

`lib/main.dart` 是应用入口，`lib/app/` 包含各功能模块、主题与存储，`lib/engine/` 包含本地阅读引擎与解析器。「设置 → 关于」自动读取由 `pubspec.yaml` 决定的 Android 安装包版本号和构建号。测试与发布脚本会校验 `YohakuAppInfo` 是否与之匹配。

`./release.sh` 支持 `arm64`（默认）、`arm32`、`universal`、`aab` 和 `all`（arm64、通用包和 AAB）。脚本用 `aapt2` 检查 APK 不含 `INTERNET` 和 `VIBRATE` 权限，输出 `dist/yohaku-v<version>-android-<abi>-release.apk` 或 `dist/yohaku-v<version>-android-release.aab` 及对应的 `.sha256` 校验文件。

## 文档

- [系统架构](docs/ARCHITECTURE.md)
- [本地存储与数据结构](docs/STORAGE.md)
- [便携数据格式规范（JSON & ZIP）](docs/DATA_FORMAT.md)
- [第三方组件与许可](docs/THIRD_PARTY.md)

## 致谢上游项目

本项目为独立开发与维护，核心本地阅读引擎源自并感谢以下开源项目：

- **[mikufoxxx/Wenku8_Flutter](https://github.com/mikufoxxx/Wenku8_Flutter)**
- **[MewX/light-novel-library_Wenku8_Android](https://github.com/MewX/light-novel-library_Wenku8_Android)**

感谢原作者及社区贡献者在本地排版与阅读引擎上的扎实工作。

## 开源协议

本项目整体源码采用 **GNU General Public License v3.0 or later（GPL-3.0-or-later）** 开源，详见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。

内置字体（Kalam、Monaspace Xenon、文楷精简版）维持各自的 **SIL Open Font License 1.1** 协议。

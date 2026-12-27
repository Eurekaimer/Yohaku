# 第三方组件与开源许可说明

## 应用源码

Yohaku整体源码采用 **GNU General Public License v3.0 or later（GPL-3.0-or-later）**，遵循上游项目 [mikufoxxx/Wenku8_Flutter](https://github.com/mikufoxxx/Wenku8_Flutter) 与 [MewX/light-novel-library_Wenku8_Android](https://github.com/MewX/light-novel-library_Wenku8_Android) 的 Copyleft 授权要求。详见 [LICENSE](../LICENSE) 与 [NOTICE](../NOTICE)。

## 内置字体（SIL Open Font License 1.1）

字体保持其各自的 SIL OFL 1.1 许可，不随应用源码改标为 GPL：

- **Kalam**（Regular / Bold）— Indian Type Foundry，完整许可见 [OFL-Kalam.txt](../assets/fonts/OFL-Kalam.txt)。
- **Monaspace Xenon**（Regular / Medium）— GitHub Next，完整许可见 [OFL-Monaspace.txt](../assets/fonts/OFL-Monaspace.txt)。
- **Yohaku WenKai**（由 LXGW WenKai GB Screen 1.530 裁剪并改名，保留 GB 2312、常用繁体、假名和界面用字）— LXGW & Klee Project Authors，完整许可见 [OFL-LXGWWenKaiScreen.txt](../assets/fonts/OFL-LXGWWenKaiScreen.txt)。

## 原生库与核心依赖

- **libmobi 0.12**（LGPL-3.0-or-later，Copyright 2014–2022 Bartek Fabiszewski）：未修改源码保留于 `third_party/libmobi/`，Android 端以独立动态库 `libmobi.so` 链接（禁用加密/DRM），完整许可见 [assets/licenses/libmobi.txt](../assets/licenses/libmobi.txt)。
- **juniversalchardet 2.0.4**（选用 MPL 1.1）：用于本地 TXT 文件字符编码自动检测，源码与许可保留于 `third_party/juniversalchardet-2.0.4/` 及 [assets/licenses/juniversalchardet.txt](../assets/licenses/juniversalchardet.txt)。
- **OpenCC 1.1.9 词典**（Apache-2.0，BYVoid 及贡献者）：仅保留未修改词典用于本地简繁显示转换，见 `assets/opencc/` 与 [assets/licenses/opencc.txt](../assets/licenses/opencc.txt)。
- **desugar_jdk_libs_nio 2.1.5**（GPL-2.0 with Classpath Exception）：Android 兼容库，完整许可见 [assets/licenses/desugar-jdk.txt](../assets/licenses/desugar-jdk.txt)。
- **dart_jieba**（MIT）、**dict_reader**、**blockchain_utils**、**archive**（MIT）、**xml**（MIT）、**html**（MIT）、**csslib**（BSD-3-Clause）、**tategaki**、**diff_match_patch**（Apache-2.0）、**crypto**（BSD-3-Clause）：随 Flutter 许可注册表一并在「设置 → 关于 → 开源许可」中完整呈现。

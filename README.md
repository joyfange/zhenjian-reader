# 枕间阅读 ZhenjianReader

一款专注本地阅读的 iOS 阅读器（SwiftUI + CoreText 原生排版）。

## 下载测试

每次推送到 `main` 都会由 GitHub Actions 自动构建 **未签名 IPA**，并发布到 [Releases](https://github.com/joyfange/zhenjian-reader/releases/latest)。

用 AltStore / Sideloadly（免费 Apple ID，7 天续签）或 TrollStore 安装。

## 当前功能（v0.2.1）

- 书架：网格 / 列表切换、搜索、按最近阅读排序、删除
- 导入 TXT / EPUB：从「文件」多选导入，或从其他 App「共享 → 枕间阅读」
- EPUB 2/3：自带 ZIP 解析、OPF 元数据、封面、nav / NCX 目录、正文样式（标题、粗斜体、引用、列表、居中）、内嵌插图
- EPUB 原书样式：解析书内 CSS（颜色、对齐、缩进、段距、字号、内嵌字体、整页背景图、图片宽度百分比、分隔线）
- iOS 26 液态玻璃界面
- 开书 / 合书动画：封面以书脊为轴翻开并放大到整屏；左边缘右滑或返回按钮缩回书架封面
- 自动识别编码：UTF-8 / UTF-16 / GB18030 / Big5
- 自动分章：第X章/回/卷、序章楔子番外、Chapter N、数字标题，无标题时按字数切分
- CoreText 分页排版，首行缩进、两端对齐
- 仿真卷页 / 平移翻页，点按左右翻页、中间呼出菜单
- 目录跳转、上一章 / 下一章
- 字号、字体、行距、段距、页边距
- 五种背景：羊皮纸、纯白、护眼绿、淡蓝、夜间，一键日夜切换
- 页眉章节名，页脚时间、电量、页码与全书进度
- 自动记忆阅读进度

## 路线图

1. ✅ 骨架：书架、TXT、分页阅读、CI 出包
2. ✅ EPUB：解析、封面、目录、插图
3. 排版增强：覆盖 / 滚动翻页、自定义字体、繁简转换、竖排
4. 书签、高亮、笔记、全书搜索
5. 语音朗读：系统 TTS、跟读高亮、定时
6. PDF、Markdown、CBZ 漫画、MOBI/AZW3
7. 替换净化规则、TXT 目录规则管理、阅读统计、WebDAV 备份、小组件

## 本地构建

```bash
brew install xcodegen
xcodegen generate
open ZhenjianReader.xcodeproj
```

# Glide · 随手一按，用完即走。

[官网](https://binink.github.io/Glide/) · [桌面预览](site-desktop.png) · [深色预览](site-dark.png) · [手机预览](site-mobile.png) · [横屏短片](../website/media/glide.mp4) · [竖屏短片](../website/media/glide-vertical.mp4) · [封面](../website/media/cover.png) · [中文字幕](../website/media/zh.vtt)

![Glide 桌面首页](site-desktop.png)

## 用途和预览

[website/](../website/) 是完整静态站点，直接打开 `website/index.html` 即可预览。站点使用相对路径、自带图片、系统字体和浏览器原生播放器，无需应用服务器、数据库或构建步骤。无统计脚本。视频由访客点击后加载。首页可点 X、V、L 键帽切换截图、剪贴板和待办，点黑色 Glide 键播放短片。在线体验区支持在湖景上拖动选区、调整范围、画框调整颜色与线宽、添加文字和遮挡、撤销及保存 PNG，也可切换长图、剪贴板和随手记。练习只使用示例数据，不读取系统剪贴板、屏幕、文件或日历。待办和速记只在当前页面存在。原生界面区里的「看演示」可从指定章节播放。

## [划词与整页翻译](https://binink.github.io/Glide/#translate)

点按单词、拖动选文或按前后词按钮，示例显示词义。没有预设词义的片段会显示所在整句的释义。支持双语、仅译文与原文切换。「试译自己的文字」使用浏览器自带的 Translator 接口，点击后检查语言包，需要下载时另行确认。关闭窗口后丢弃输入、结果并取消未完成请求。没有访客内容采集或远程翻译后备服务。

维护时同步检查 #chrome 中的扩展 ZIP、校验值和使用指南，保留 #translate 作为稳定入口。检查脚本包含点词、拖选短语、复制、模式切换、关闭试译和版本链接。真实试译需另用支持内置翻译并已准备好语言包的 Chrome 验证。

## 产品短片《周六，东岸见》

一场周末骑行从一条英文通知开始。首屏下载按钮旁可直接播放。官网视频区可以跳到下面七个章节。

| 时间 | 情境与操作 |
| --- | --- |
| 00:00 | 在 Mac 上选中英文，使用 ⇧⌘D 直接翻译。需要事先开启该快捷键与直接翻译，无需浏览器扩展 |
| 00:06.75 | 开启剪贴板记录后，⇧⌘V 搜「码头」，取回并粘贴集合时间 |
| 00:13.50 | ⇧⌘L 记下借两辆自行车，回车保存 |
| 00:19.50 | 经参与者同意录下麦克风声音，保存后本机转录。转录演示已加速 |
| 00:26.25 | 启用访达扩展后，在当前文件夹右键新建 Markdown 文件，填写文件名并创建 |
| 00:33 | ⇧⌘X，给白桥画框，选颜色和线宽，⌘↩ 复制返回 |
| 00:39 | 截图时按 2，框住正文，向下滚动时看右侧拼接预览 |

全片 48 秒，每秒 60 帧，H.264 画面与 AAC 立体声。横屏 1920 × 1080，竖屏 1080 × 1920，分别构图。窄屏竖向窗口优先播放竖版，可开启简体中文字幕。片尾链接指向 [BinInk/Glide](https://github.com/BinInk/Glide)。

影片使用简化的界面动画和虚构的样例数据。按键、选文、地图、转录与译文为演示内容。截图与待办等功能的原生窗口见官网「查看大图」。Mac 划词翻译需 macOS 14.4 或更新版本，内嵌译文需要 macOS 15 或更新版本与相应语言包。转录另需本机语音资源。

## 本机入口与公开入口

本机默认打包后，使用 file 地址打开 website/index.html 并加上 ?local=1，才会尝试读取同级 build 目录的本机包标记。常规页面提供 GitHub Release 上的公开测试包、校验文件和源码。如发布公开安装包，先核对分发签名、公证状态和 SHA-256，再更新网页版本和下载入口。更改版本号时同步检查网站文案、playground.js 中的本机包路径与 check-site.cjs。

## 通过 GitHub Pages 发布

官网 [binink.github.io/Glide/](https://binink.github.io/Glide/) 使用 [gh-pages 分支](https://github.com/BinInk/Glide/tree/gh-pages) 根目录。第一次发布的提交为 [fff0c63](https://github.com/BinInk/Glide/commit/fff0c63a93226d4ffc0f5f60a7926e2ebcc99915)。GitHub 仓库 About 已链接至官网。首页下载指向 0.13.0 的 Mac 预览版和独立 Chrome 扩展。修改 main 不会自动发布站点。[pages.yml](pages.yml) 是未启用的备选模板。

更新网站时，先在项目根目录运行 \`node promo/check-site.cjs\`，然后在单独的 gh-pages 检出目录更新对应文件，保留根目录的 \`.nojekyll\`。仅同步 website 中的 index.html、glide.svg、site.css、site.js、playground.js、translation.css、translation.js 和 media 下的图片、MP4、VTT。offline-lake.js 只在双击本地文件时使用。发布前检查变更列表，勿上传 build、本机 DMG 或未审查的桌面截图。推送 gh-pages 后，用 \`node promo/check-site.cjs --public\` 对正式地址复验。测试使用 Playwright 与 Chrome。

若仓库更名或改用自定义域名，记得同步仓库 About、canonical、分享封面、源码链接、影片片尾、字幕和检查脚本。

## 后续维护

- [键帽渲染器](keys/render.sh) 在 macOS 上使用 clang++、Node 和 sharp。运行 \`./promo/keys/render.sh\` 重新生成 caps.webp 的六颗独立键帽与 shadow.webp 阴影层。桌面指针控制微倾斜，悬停和按压只移动对应按键，触摸目标不会移位。已启用减少动态效果时不播放这些动画。构图变化时，按命令输出的坐标检查 site.css 中四个点击位置。

- [Lake.swift](../Packaging/Lake.swift) 绘制供官网、影片和 [磁盘映像](../Packaging/README.md) 使用的同一幅湖景。重绘可执行 ./Packaging/draw.sh。品牌图形与 [GlideSymbol.swift](../Sources/GlideSymbol.swift) 保持一致。
- [Film.swift](Film.swift) 以矢量图形编排镜头、鼠标、文字输入与滚动动画。发布时请保留演示说明。画面里的数据均为产品演示样例，未录入私人桌面或剪贴板。
- `website/media/` 中的 focus、ink、scroll、quick、night、today 分别对应悬停窗口、原位标注、滚动预览、浅深色今日待办和工作台。今日待办与工作台来自 0.12.0。paste 是 0.11.3 的深色快选样例。参考 [Previews](../Previews/) 中的界面生成逻辑。更新图片时，先检查示例内容和尺寸，这些图片供网站的原生界面预览使用。
- [Score.py](Score.py) 将弱奏立式钢琴与大提琴编成一首 16 小节的配乐，速度约每分钟 80 拍，导出为 48 kHz 立体声。[音色与 CC0 来源](audio/README.md)随项目保存，渲染时无需联网。`website/media/zh.vtt` 与 `website/site.js` 中的本地字幕内容需要同步。离线字幕用来兼容浏览器对本地字幕文件的访问限制。更新影片时请同步调整 render.sh 的关键帧、website/index.html 的章节与时长，以及 check-site.cjs 中对应的断言。媒体链接带版本参数，重新发布时一起更新，避免浏览器复用旧片。
- 仅维护网页文案时无需重做视频。重做两版短片需要 macOS、Swift、装有 NumPy 的 Python 3 和带 libx264、FLAC 及 AAC 的 FFmpeg。本次使用 FFmpeg 7.1。执行下列脚本会更新网站中的横竖版 MP4 和分享封面，先保存自己的修改。

```sh
./promo/render.sh
# 也可指定已安装的 Python 和 FFmpeg
# PYTHON=/path/to/python3 FFMPEG=/path/to/ffmpeg ./promo/render.sh
```

## 验证

维护者可用 Node.js、Playwright 和已安装的 Chrome 执行 `node promo/check-site.cjs`。检查脚本只在运行时启用随机端口的本机测试站，模拟项目子路径。测试会替代剪贴板写入接口，不访问系统剪贴板。运行网站本身不需要这些依赖。

2026-12-15 在 macOS 上用无头 Chrome 测试 1440、1024、768、390、320 像素视口及 1280 像素本地文件入口。检查通过的项目包括页面宽度、三颗字母键的点击位置、四项在线体验、PNG 导出尺寸和签名头、模拟输入法组合键、五项原生界面预览、章节定位、十五条字幕和片尾地址、视频方向、Esc 暂停与返回焦点、下载入口及复制命令内容。两份成片均用 FFmpeg 完整解码，抽取画面核对片尾署名。浏览器测试使用合成的组合输入事件，未验证物理中文键盘、真实 iPhone 或 Safari。

# Glide 网页翻译

Chrome 桌面版 138 起可检查内置 Translator 能力。设备、浏览器策略和语言对都会影响可用性，扩展启动时会先检查。无需登录 Glide 或申请密钥。Mac 划词使用 Apple 的翻译框架，和 Chrome 分别管理语言包。

## 第一次使用

1. 打开 Glide 的「使用偏好 → 本机翻译 → 导出 Chrome 扩展」，选择一个长期保留的位置。也可以解压单独的扩展 ZIP，或直接用本项目的 [GlideTranslate](GlideTranslate/) 目录。
2. 在 Chrome 打开 chrome://extensions，开启开发者模式，点「加载已解压的扩展程序」。选择包含 manifest.json 的 GlideTranslate 文件夹。请先核对代码来源，只加载自己信任的扩展。请勿移动或删除 Chrome 正在使用的目录。
3. 打开普通的 HTTPS 英文网页，点击扩展图标。默认英译简中。若提示「下载并翻译」，点一下并保持弹窗打开。可以中途取消准备。若下载没有进展，检查网络和 Chrome 的组件更新政策。扩展不会自动切到远程翻译。
4. 选「双语对照」或「仅译文」。按 ⌥A 切换翻译与原文。若快捷键被占用，在 chrome://extensions/shortcuts 修改。按需开启「自动翻译本站」，关闭后不再为之后的访问自动翻译。当前页面可点「显示原文」复原。
5. 在「语言包与网站权限」可检查语言包、取消各站点的自动翻译。移除扩展请通过 Chrome 的扩展管理页。

## 处理范围和隐私

- 手动点击插件或快捷键后，用 activeTab 临时访问当前标签页。开启自动翻译时才申请对应网站的可选权限。Chrome 的站点授权不区分端口，Glide 的自动启用偏好会额外匹配端口。
- 在页面的隔离环境中按需翻译靠近视口的正文，滚动和新段落会继续处理。双语模式按段展示。仅译文模式替换文本节点，保留链接和点击行为。恢复原文时只恢复仍是扩展所写内容的节点，尽量避免覆盖网页的新内容。
- 语言和模式、简洁模式及用户开启自动翻译的站点保存在 Chrome 本地。页面文本与译文不进扩展存储，不发送给 Glide、微软或第三方 AI 服务。译文显示在原网页里，网页自己的脚本也可能读取到。对敏感内容优先使用 Mac 划词小窗。
- 跳过输入框、可编辑区、代码、表单和声明不翻译的区域。当前只处理顶层页面。不覆盖图片、视频、跨域框架、Shadow DOM、内置 PDF 阅读器、浏览器设置页及 Chrome 扩展商店。长句跨链接、包含大量内嵌代码或语言混杂时，优先选双语对照。
- 两种本机引擎均需先备齐相应语言包。已安装的语言包可在本机使用，首次准备和组件更新可能需要网络。浏览器或系统可能限制特定语言或设备。参考 [Chrome 内置翻译](https://developer.chrome.google.cn/docs/ai/translator-api?hl=en)、[activeTab](https://developer.chrome.google.cn/docs/extensions/develop/concepts/activeTab?hl=en) 和 [Apple Translation](https://developer.apple.com/videos/play/wwdc2024/10117/)。

## 开发与验证

安装 Playwright 和配套 Chrome for Testing 后，运行 node Browser/check.cjs。该脚本只在临时配置加载测试副本，授权回环测试站点。先检查真实 API 的语言包状态，再用固定返回内容测试页面还原、异步取消、动态段落、站点自动翻译和关闭。设置 GLIDE_EXTENSION_PREVIEWS 可保存浅深色弹窗。没有使用测试替身生成正式安装包。

手工验收时请另测已安装语言包的整页翻译、切换语向、翻译时刷新页面、取消后再次启用、拖动选择后保留链接、真实权限拒绝和快捷键冲突。打包文件清单维护在 build.sh，测试脚本不会进入应用资源。

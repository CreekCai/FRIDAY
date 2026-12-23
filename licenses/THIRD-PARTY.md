# FRIDAY 1.0 候选版 · 第三方清单与分发核对

2026-12-23 核对。本次只交付主应用。**尚未确认 Skydive 的第三方接入与公开分发许可，以及部分品牌使用范围。请勿将候选包公开发布。**

## 随主应用分发的内容

| 内容 | 版本与用途 | 随附声明 |
|---|---|---|
| Freefall | 设备登录、实时通道、推理选项与用量解析的参考及移植，具体快照见下文 | [Freefall-MIT.txt](Freefall-MIT.txt)，Copyright (c) 2026 Ivan Malison，MIT |
| Lucide / Feather | 本机 lucide 1.8.0 与基线 26 个导出图标的图形数据逐一匹配。主界面仍使用其中的账户、后退、进入、设置、历史、关闭、麦克风、关麦、播放和停止等图标，项目调整了颜色与线宽 | [Lucide-LICENSE.txt](Lucide-LICENSE.txt)，含 Lucide 的 ISC、Feather 衍生图标的 MIT 和两份原版权声明 |
| LLVM libc++ | ARM64 的 libc++_shared.so。来自本机构建工具 6.1.1.280 中的 OpenHarmony Native SDK 6.1.1.125，API 24，工具链 clang 15.0.4 | [LLVM-NOTICE.txt](LLVM-NOTICE.txt)，完整复制 SDK 的 native/llvm/NOTICE，含 Apache 2.0、LLVM 例外及随附历史许可。整份工具链声明保留，未将其中全部工具作为运行时依赖 |

这三份英文原件也位于主应用的 `resources/rawfile/licenses/`。FRIDAY 源码与 Freefall 一样采用 [MIT 许可证](../LICENSE)。重分发时须保留相应的版权和许可声明。图标与运行库适用上表所列的各自许可。[MIT 模板](https://opensource.org/license/mit)只用于核对，随包正文取自上游项目。

### Freefall 版本证据

- 0.9.12 的说明注明参考 [v0.13.2，提交 7b508dd](https://github.com/colonelpanic8/freefall/tree/7b508dd4041db8dea4e6923ba40ccaf1b7f30d86)。比对 [ChatGptLogin.kt](https://github.com/colonelpanic8/freefall/blob/v0.13.2/android/app/src/main/java/io/github/colonelpanic8/freefall/auth/ChatGptLogin.kt)、[SkydiveSignaling.kt](https://github.com/colonelpanic8/freefall/blob/v0.13.2/android/app/src/main/java/io/github/colonelpanic8/freefall/skydive/SkydiveSignaling.kt) 与本地 SkyClient.ets，设备登录标识、验证页面、会话地址和命令平台约定相符。鸿蒙应用使用原生会话管理和本地 ArkWeb 页面，不附带上游 Android 或 Rust 程序。
- 旧说明关于推理档位的[链接](https://github.com/colonelpanic8/freefall/blob/307976d87f968b4bf3e6aa1940c431041d6465f7/src/config.rs)实际指向 Cargo 0.13.3。SkyUsage.ets 的注释与旧说明另指向主分支的 [usage.rs](https://github.com/colonelpanic8/freefall/blob/3336591389548da5f3ea1623e0508e1a835e53d5/src/usage.rs) 和 [bar/usage.rs](https://github.com/colonelpanic8/freefall/blob/3336591389548da5f3ea1623e0508e1a835e53d5/src/bar/usage.rs)。此处将对应文件固定到已核对的 3336591，Cargo 0.15.0。旧工程未记录当时主分支的完整提交号，无法精确回溯每行来源。
- 已核对 [v0.13.2](https://github.com/colonelpanic8/freefall/blob/v0.13.2/LICENSE)、[307976d](https://github.com/colonelpanic8/freefall/blob/307976d87f968b4bf3e6aa1940c431041d6465f7/LICENSE)、[3336591](https://github.com/colonelpanic8/freefall/blob/3336591389548da5f3ea1623e0508e1a835e53d5/LICENSE) 的 LICENSE，均为同一文件，Git 文件标识为 `b41f23c82341a5169a339c80b270c55189f6db66`。取自 v0.13.2 的原文件为 1,069 字节。工程既有 UPSTREAM-LICENSE.txt 另存了末尾空行，保留原样。

### 其他资源与依赖

- Lucide 图形由历史的 `delivery/branding-080.cjs` 导出。1.8.0 的 LICENSE、本地 LUCIDE-LICENSE.txt 和 [Lucide 上游原件](https://github.com/lucide-icons/lucide/blob/e715245d62667c800e7f54c94b1b023692e900a3/LICENSE) 逐字节一致。图形比对针对整理前的资源，已从构建移出的图标不属于本次交付界面。
- 应用标志、托盘图和声波背景沿用本地工程。可在旧设计文件 Freefall-Design/Design.md、art.js 和 branding-080.cjs 追溯标志与波形设计。应用图标可用本机 sharp 0.35.5 从历史 Freefall-logo.svg 逐字节复现。1.0 将后台、扬声器和静音按钮的旧图形更换为本地 Lucide 1.8.0 的 Download、Volume2、VolumeX，沿用项目线宽和颜色。
- 主工程无远程 OHPM 运行时依赖。entry 仅引用本地 libprobe.so（类型包 1.0.0），由 probe.cpp 与 capture.cpp 编译。CMake 链接的 NAPI、输入、采屏、编解码、窗口及缓冲区库由设备提供。编译工具运行库来源已单列。
- ArkWeb 加载项目本地网页和内嵌脚本，使用系统 WebRTC 等功能。未发现打包的外部网页脚本库、字体、录音或语音模型。鸿蒙离线朗读由系统提供，音色可能需额外下载。云端语音仅使用服务接口。上述系统能力受设备、系统及其条款约束。
- Node.js、Playwright、浏览器、sharp、图标导出工具和鸿蒙工具链仅用于开发、测试或制图，未将这些工具本身作为主应用的组成部分分发。

### 原件 SHA-256

```text
DA3633CDE9E25125149335C0B0110CD85EA8CEBF8797FFFEAE14712DE4AA6AF0  Freefall-MIT.txt
B495047BD93A9B06913511076F504DABA17D5BBEB3E0650F3BB53A4220329C57  Lucide-LICENSE.txt
636907296DA575EAD84810F7CAA8A3C804C4416B7EF8290E3EE103277195BC04  LLVM-NOTICE.txt
388E0DF23D7BFDDC2EA01B4E87F8DC359E33DF1A7A44705E0A672609EE45B2F9  SDK 原版 libc++_shared.so
```

## 账户、服务和公开分发

### ChatGPT 与 Skydive

[官方产品说明](https://openai.com/index/meet-skydive/)涵盖 ChatGPT 桌面应用及套餐用量限制。[Codex 登录说明](https://developers.openai.com/codex/auth/)介绍设备码授权。[面向第三方的 ChatGPT 登录](https://developers.openai.com/siwc/request-client-id)另有客户端登记、审核与发布流程。这些材料均未确认 FRIDAY 可沿用其他客户端身份接入 Skydive 或公开分发。

- 现有实现使用上游的设备登录客户端标识、Freefall 的 originator 字段和 macos 命令约定，User-Agent 已更新为 FRIDAY/1.0，访问 ChatGPT 的实时会话与用量接口。客户端标识不属于用户密钥。公开分发前需确认这些标识及接口适用于 FRIDAY，取得所需授权或改用正式支持的接入方式。不要根据登录成功推定公开分发获准。
- [个人使用条款](https://openai.com/policies/terms-of-use/)限制分发服务、逆向、程序化提取及规避安全措施等行为。[企业和开发者协议](https://openai.com/policies/services-agreement/)第 2.2、3.3 条约定 API 集成及限制。不能把对正式 API 的集成许可扩展到本应用所用的每个接口。
- 用户需在[服务支持地区](https://help.openai.com/en/articles/7947663-chatgpt-and-openai-api-supported-countries-and-territories)使用有相应权限的本人账号，并获得工作区许可。不得共用凭据、绕过限制或承诺额度。[品牌规范](https://openai.com/brand/)要求明确独立身份。FRIDAY 独立开发，未获 OpenAI 或 Freefall 的官方背书。

### 千问实时语音

[实时合成文档](https://help.aliyun.com/zh/model-studio/realtime-tts-user-guide)与[音色表](https://help.aliyun.com/zh/model-studio/qwen-audio-tts-voice-list)列有 qwen-audio-3.1-tts-flash。用户按所选地域、业务空间和账户自行开通及付费。试听会发送测试句，实际朗读会发送待朗读文字。只能使用有权处理的文字和音色，需核实个人信息授权与跨境处理条件。

- 国内站[百炼服务协议](https://terms.alicdn.com/legal-agreement/terms/common_platform_service/20230728213935489/20230728213935489.html)第 4.3、4.6、6.2、7.2 条涉及对外服务、必要的内容标识、转售限制、数据授权与品牌展示。公开分发前需确认名称、标识、语音素材及应用场景的授权，按实际情况核对所需备案和证明。[官方常见问题](https://help.aliyun.com/zh/model-studio/faq-about-alibaba-cloud-model-studio)提供应用上架合作协议申请说明。
- 国际站按[相应协议](https://www.alibabacloud.com/help/en/model-studio/related-agreements)与[产品条款第 4.48 节](https://www.alibabacloud.com/help/en/legal/latest/alibaba-cloud-international-website-product-terms-of-service-v-3-8-0)核对，含必要授权、数据责任、不得擅自转售及附加许可。协议取决于签约主体及账户，不可只凭服务器地域判断。
- 这些核对未涉及真实账号、付费请求、申请合作协议或取得书面授权。发布时需按目标市场和届时生效的协议重新核实。

## 公开源码与分发安装包前的核对事项

以下为当前试用实现的风险说明，不代表已经取得服务商授权。仅发布源码、提供可下载的应用和运营面向公众的在线服务有不同影响。

- **源码与接口**。保留 MIT、Lucide 和 LLVM 原始声明。Freefall 在[协议说明](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md)中将相应服务描述为没有公开文档。[开源应用使用 ChatGPT 套餐](https://developers.openai.com/siwc/token-sharing-open-source)面向符合条件的 Responses API 请求，并有独立的注册和授权流程。尚无依据将其延伸到现有 Skydive 会话、用量查询或沿用的客户端标识。发布前应取得适用的确认或改用获准的接入方式。请勿将本项目宣传成官方合作产品。
- **安装包和工具链**。安装包应保留随附的第三方许可。请核对构建工具的获取渠道与使用协议，不要把整个 SDK、签名证书、密钥或私有配置打进源码或下载包。未签名仅表示没有应用签名，仍可能涉及软件分发。
- **账号、语音和数据**。请结合实际部署地区、受众、签约主体、数据接收方与保存期限核实授权。当前版本通过[离线隐私政策](../entry/src/main/resources/rawfile/privacy.txt)说明用途和清除方式。界面提示不能替代适用的单独同意、跨境处理手续或服务商许可。公开前应提供有效的隐私联系渠道，并验证撤回、删除和投诉流程。
- **生成内容**。当前试用版将合成语音说明保留在语音设置和隐私政策中。试听不播报合成提示，浮窗和文字回复不单独标注。对外提供服务或传播内容时，应结合场景核对[生成式人工智能服务管理暂行办法](https://www.cac.gov.cn/2023-07/13/c_1690898327029107.htm)和[人工智能生成合成内容标识办法](https://www.cac.gov.cn/2025-03/14/c_1743654684782215.htm)的适用范围，以及音频、界面、导出文件的显式和隐式标识要求。公开分发前应按适用要求补齐相应标识，不能仅凭现有说明认定全部合规。
- **仓库可见性**。转为公开前重新审计所有分支、历史、标签、工作流、日志和产物。GitHub 会公开 [Actions 历史和日志](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility)，登录且有读取权限的人可以[下载未过期的产物](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)。仅隐藏 Release 不能限制这些下载。

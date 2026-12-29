<p align="center">
  <img src="./docs/images/logo.png" alt="Octocat Logo" width="104" />
</p>

<h1 align="center">Octocat</h1>

<p align="center">
  <b>像刷小红书一样刷 GitHub · Browse GitHub like RedNote</b>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/SwiftUI-iOS%20%C2%B7%20macOS%20%C2%B7%20visionOS-0A84FF?style=flat-square" alt="SwiftUI Apple Platforms" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square" alt="Zero Dependencies" />
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-1C1E22?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <a href="#界面预览">界面预览</a> ·
  <a href="#功能亮点">功能亮点</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#架构与测试">架构与测试</a> ·
  <a href="#数据说明">数据说明</a>
</p>

原生 SwiftUI 打造的 GitHub 开源发现客户端，**零第三方依赖**。借鉴小红书的双列瀑布流与沉浸式卡片体验，让你像刷图文社区一样轻松发现好项目、追踪关注开发者的最新动态，并顺手阅读 README、使用 **AI 速览与源码追问**、同步管理 Star / Watch / Fork。

---

## 界面预览

<table>
  <tr>
    <td align="center" width="25%">
      <img src="./docs/images/discover.png" alt="发现" width="100%" /><br />
      <sub><b>发现</b></sub>
    </td>
    <td align="center" width="25%">
      <img src="./docs/images/following.png" alt="关注" width="100%" /><br />
      <sub><b>关注</b></sub>
    </td>
    <td align="center" width="25%">
      <img src="./docs/images/ranking.png" alt="热榜" width="100%" /><br />
      <sub><b>热榜</b></sub>
    </td>
    <td align="center" width="25%">
      <img src="./docs/images/channels.png" alt="频道管理" width="100%" /><br />
      <sub><b>频道管理</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="25%">
      <img src="./docs/images/detail.png" alt="仓库详情" width="100%" /><br />
      <sub><b>仓库详情</b></sub>
    </td>
    <td align="center" width="25%">
      <img src="./docs/images/ai-summary.png" alt="AI 速览" width="100%" /><br />
      <sub><b>AI 速览</b></sub>
    </td>
    <td align="center" width="25%">
      <img src="./docs/images/profile.png" alt="用户主页" width="100%" /><br />
      <sub><b>用户主页</b></sub>
    </td>
    <td align="center" width="25%">
      <img src="./docs/images/activity.png" alt="动态时间线" width="100%" /><br />
      <sub><b>动态时间线</b></sub>
    </td>
  </tr>
</table>

## 功能亮点

### 首页（发现 & 关注）
- **错落瀑布流与多风格封面**：双列卡片自动呈现 Open Graph 预览图、荧光笔语录卡与暗色海报三种风格，即使没有自定义封面图的仓库也能保持丰富的视觉层次。
- **双池推荐与自定义频道管理**：默认提供 `推荐`、`TypeScript`、`Python`、`Go`、`Rust`、`Swift` 频道，支持点击展开按钮进入频道管理，拖拽排序、增删预设频道并添加自定义关键词 / 编程语言频道；发现流同时融合「近期活跃」与「近期新秀」双搜索池，下拉即可「换一批」并避开已浏览页码。
- **关注动态流**：按最近推送时间汇总关注开发者的原创仓库（自动排除 Fork）；顶部头像栏支持点击筛选单个开发者，再次点击恢复全部。

### 热榜
- 展示 **近 7 天** / **近 30 天** 内新建的高星项目 Top 20，突出 Top 3 视觉层级，支持分周期缓存与下拉刷新。

### 仓库详情 & 发布者主页
- **原生 README 阅读器**：自研零依赖 Markdown 解析器，原生渲染标题、代码块、表格、任务列表、GitHub Alerts 与图片/徽章排布，并支持点击相对链接直接切换阅读仓库内的其他 `.md` 文档。
- **AI 速览与源码追问**：详情页右上角一键唤起 **AI 速览**（OpenAI 兼容接口，支持 SSE 流式输出），拉取仓库文件树并按需读取源码，以清爽的编辑风格 Markdown（自动过滤装饰性 Emoji）总结项目定位、核心亮点、技术栈与上手方式；自动折叠展示推理模型的 `reasoning_content` 思考过程；底部常驻输入框支持围绕项目继续多轮追问并展示「参考源码」出处（当前打开其他 `.md` 文档时也会作为追问参考）；README 缺失或过短时自动补拉根目录结构与关键清单/入口文件。
- **快捷互动**：支持一键复制仓库全名、分享链接，以及在底部操作 **Star**、**Watch** 和 **Fork**。
- **发布者主页**：点击卡片底部、热榜行或详情页顶部的发布者头像/昵称即可进入个人或组织主页，查看公开仓库与动态时间线；个人主页还会展示公开的 Star 列表。

### 个人主页 & 侧边栏
- **沉浸式个人主页**：支持自定义封面（内置「深林雾色」「午夜深海」「暮色紫烟」「暗夜微光」「极光松影」5 套哑光预设，也可从相册选取），集中展示获 Star 总数（为 0 时自动隐藏）、我的仓库、Star 列表与公开动态。
- **侧边栏工具箱**：
  - **浏览记录**：自动保存最近打开的 50 个仓库，支持一键清空。
  - **AI 模型设置**：内置 OpenAI / DeepSeek / 通义千问 / Gemini / OpenRouter / Ollama（本地） / 自定义模板，API Key 加密存于 Keychain，支持自定义系统提示词与测试连接。
  - **外观模式**：行内即时切换「跟随系统 / 浅色 / 深色」。
  - **清除缓存**：显示本地缓存大小，确认后清理浏览记录、网络响应缓存、仓库更新日期缓存与 AI 速览缓存（不影响已保存的 Star、封面设置与 AI 模型配置）。

### 体验细节
- **免登录即用，按需授权**：无需登录即可浏览发现页、热榜、搜索、阅读 README 与查看公开主页；访问关注流或操作 Star / Watch / Fork 时自动唤起统一登录页，凭据加密保存于系统 Keychain。
- **流畅过渡与多端适配**：全应用页面与 Tab 切换采用统一骨架屏过渡，无冗余加载文案；原生适配浅色 / 深色模式，支持 iOS、macOS 与 visionOS 编译。

## 快速开始

### 环境要求
- **Xcode**：`27.3` 或更高版本（内置 Swift `6.2` 工具链）
- **最低部署版本**：iOS `27.2.1` / macOS `27.2.1` / visionOS `27.3`

### 1. 克隆并运行

```sh
git clone https://github.com/lanhaizhou/octocat.git
cd octocat
open octocat.xcodeproj
```

在 Xcode 中选择 `octocat` Scheme 与目标模拟器或设备直接运行；真机调试时在 **Signing & Capabilities** 中按需选择自己的开发团队。

> [!TIP]
> 无需登录即可直接刷发现页、看热榜、搜索、阅读 README 并查看公开主页。

### 2. 登录 GitHub 账号（可选）

应用支持在客户端内直接登录 GitHub（**零后端**），凭据加密保存在系统 **Keychain** 中，并自动处理短期 Token 的静默刷新：

- **方式一：GitHub 设备码授权（Device Flow，推荐）**
  1. 在 [GitHub Developer Settings](https://github.com/settings/applications/new) 创建一个 OAuth App，勾选 **Enable Device Flow**（无需 `client_secret`）。
  2. 将公开的 `Client ID` 写入 [`GitHubOAuthConfig.defaultClientID`](./octocat/Services/GitHubOAuthConfig.swift) 或 `Info.plist` 的 `GITHUB_OAUTH_CLIENT_ID`；若未预置，也可直接在登录页切换至设备码模式后输入 `Client ID`。
  3. 启动应用后在「我」、首页「关注」或详情页 Star / Watch / Fork 入口点击 **「登录 GitHub」**，按引导复制 8 位验证码前往 GitHub 官方页完成授权即可。

- **方式二：Personal Access Token（应用内登录）**
  在登录页点击「使用个人访问令牌登录」，直接粘贴含 `read:user`、`public_repo`、`notifications` 权限的 Classic Token，验证通过后存入 Keychain。

### 3. 配置 AI 速览模型（可选）

- **方式一：应用内配置（推荐）**
  在「我」侧边栏打开 **「AI 模型设置」**（或首次在详情页点击右上角 `sparkles` 图标时按引导进入），选择预设模板（OpenAI / DeepSeek / 通义千问 / Gemini / OpenRouter / 本地 Ollama / 自定义）并填写接口地址、Model 与 API Key（加密存于 Keychain，本地 Ollama 可留空），点击「测试连接」验证后保存即可。
- **方式二：启动环境变量回退（仅开发调试）**
  未在应用内保存配置时，可在 Xcode Scheme 的启动环境变量中设置 `AI_API_BASE_URL`、`AI_API_KEY`、`AI_MODEL` 作为默认回退。

> [!WARNING]
> 请勿将个人 GitHub Token 或 AI API Key 硬编码进源码或随构建产物分发；应用内配置的凭据均加密保存在系统 Keychain 中。

## 架构与测试

### 项目结构

```text
octocat/
├── octocat/
│   ├── Models/          # 仓库、账号、动态、频道、认证会话与 AI 配置等数据模型
│   ├── Services/        # GitHub REST/OAuth API、OpenAI SSE、上下文构建、Keychain 与状态服务
│   ├── ViewModels/      # 发现、关注、热榜与主页状态（当前账号与公开主页共用 ProfileViewModel）
│   └── Views/
│       ├── AI/          # AI 速览与流式追问 Sheet、AI 模型设置页
│       ├── Auth/        # GitHub 登录 Sheet（Device Flow + PAT 备选）
│       ├── Feed/        # 发现 / 关注双列瀑布流与卡片视图
│       ├── Ranking/     # 近 7 天 / 近 30 天热榜
│       ├── Detail/      # 仓库详情与自研 Markdown 解析/渲染器
│       ├── Profile/     # 个人/组织主页、动态时间线、封面选择器与浏览记录
│       └── Components/  # 错落封面、瀑布流网格、流式标签与骨架屏等复用组件
├── Tests/               # 网络、认证与刷新、AI 流式与缓存、状态管理与 Markdown 解析回归测试
├── docs/images/         # Logo 与界面预览截图
└── Package.swift        # 供 SwiftPM 独立测试业务逻辑的描述文件
```

### 技术栈

| 维度 | 实现方案 |
| --- | --- |
| UI 框架 | SwiftUI（零第三方依赖） |
| 状态管理 | Observation（`@Observable`） |
| 异步并发 | Swift Concurrency（`async/await`、`TaskGroup`） |
| Markdown 渲染 | 自研原生解析器（支持 GFM、Alerts、表格与仓库内文档切换） |
| 网络接口 | GitHub REST API（`2022-11-28`） |
| 单元测试 | Swift Testing（`URLProtocol` 进程内模拟，完全离线） |

### 运行离线测试

在仓库根目录执行以下命令即可运行业务逻辑与 Markdown 解析的回归测试：

```sh
swift test
```

测试使用临时网络会话和模拟响应，无需联网或 GitHub 账号。SwiftPM 仅用于编译业务逻辑与测试，应用本体与图标仍由 Xcode 工程构建。

## 数据说明

<details>
<summary>展开查看接口抓取范围与统计口径</summary>

- **关注流**：头像栏最多加载 100 位关注对象；综合列表取前 50 人各自最近推送的 20 个仓库，排除 Fork 并去重后最多显示 120 个；单人筛选从该用户最近推送的 100 个仓库中筛选。
- **个人主页与 Star**：主页展示最近更新的 100 个仓库；个人公开 Star 最多显示 30 个，登录账号同步最近 500 个 Star；列表标题中的数字表示已加载数量。
- **获 Star 统计**：优先按公开仓库分页汇总；超过 1,000 个仓库时取首批仓库与高星搜索结果中的较大合计值，统计不完整时会标注「部分」。

</details>

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。

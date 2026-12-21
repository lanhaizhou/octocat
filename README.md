<p align="center">
  <img src="./docs/images/logo.png" alt="Octocat Logo" width="104" />
</p>

<h1 align="center">Octocat</h1>

<p align="center">
  像刷小红书一样刷 GitHub · Browse GitHub like RedNote.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/SwiftUI-iOS%20%2F%20macOS-0A84FF?style=flat-square" alt="SwiftUI" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/License-MIT-black?style=flat-square" alt="MIT License" />
</p>

使用原生 SwiftUI 打造的 GitHub 开源发现客户端（零第三方依赖），借鉴小红书的双列瀑布流与沉浸式交互，让你轻松滑动发现有趣的项目、追踪关注的开发者动态，并顺手阅读 README 与管理 Star。

## 界面预览

<table>
  <tr>
    <td align="center"><b>发现</b></td>
    <td align="center"><b>关注</b></td>
    <td align="center"><b>热榜</b></td>
    <td align="center"><b>详情页</b></td>
    <td align="center"><b>个人主页</b></td>
  </tr>
  <tr>
    <td align="center"><img src="./docs/images/discover.png" alt="发现" width="170" /></td>
    <td align="center"><img src="./docs/images/following.png" alt="关注" width="170" /></td>
    <td align="center"><img src="./docs/images/ranking.png" alt="热榜" width="170" /></td>
    <td align="center"><img src="./docs/images/detail.png" alt="详情页" width="170" /></td>
    <td align="center"><img src="./docs/images/profile.png" alt="个人主页" width="170" /></td>
  </tr>
</table>

## 核心功能

### 首页（发现 & 关注）
- **发现**：双列错落瀑布流，支持 `推荐`、`TypeScript`、`Python`、`Go`、`Rust`、`Swift` 频道切换、关键词搜索与下拉换一批。
- **关注**：聚合你关注的 GitHub 开发者动态（Star、Fork、Release、新建与开源仓库），顶部横向头像栏支持按单个开发者筛选（再次点击取消筛选恢复全部）。

### 热榜
- 展示 **近 7 天** / **近 30 天** 内新建的高星项目 Top 20，支持 Top 3 视觉层级与下拉刷新。

### 仓库详情 & 发布者主页
- **详情页**：原生 Markdown README 渲染、仓库内 Markdown 文档无缝切换、点击复制仓库全名，右上角提供纯图标 Star 与分享。
- **发布者主页**：点击卡片底部、热榜行或详情页顶部的发布者头像/昵称即可进入个人或组织主页，查看获 Star 总数、公开仓库与公开 Star。

### 我 & 侧边栏
- **沉浸式个人主页**：支持自定义封面（内置 5 套哑光预设或从相册选取），展示获 Star 总数（为 0 时自动隐藏）、我的仓库与 Star 列表（配置 Token 后与 GitHub 双向同步）。
- **侧边栏**：
  - **浏览记录**：自动保存最近打开的 50 个仓库，支持一键清空。
  - **外观模式**：行内即时切换「跟随系统 / 浅色 / 深色」。
  - **清除缓存**：显示本地缓存大小，确认后清理浏览记录与本地缓存（不影响已保存的 Star 与封面设置）。

### 体验细节
- 全应用页面与 Tab 切换采用统一骨架屏过渡，无冗余加载文案。
- 原生适配浅色 / 深色模式与多平台编译（iOS / macOS）。

## 快速开始

### 环境要求
- Xcode 16+（支持 SwiftUI `@Observable` 与 Swift Concurrency）
- iOS / macOS 模拟或真机设备

### 配置环境变量（可选）
项目使用根目录的 `.env` 文件读取 `GITHUB_TOKEN`（`.env` 已加入 `.gitignore`，不会被提交到 Git）。

```bash
cp .env.example .env
```

编辑 `.env` 并填入你的 GitHub Personal Access Token：

```env
GITHUB_TOKEN=你的_GitHub_Personal_Access_Token
```

> 不配置 Token 也可匿名浏览「发现」与「热榜」，并在本机收藏 Star；配置 Token 后可大幅提升 API 限额，并开启「关注」动态、个人资料与 Star 双向同步。

如需开启 Star / 取消 Star 同步，请为 Token 授予以下权限之一：
- **Fine-grained token**：开启 `Account permissions` → `Starring`（`Read and write`）
- **Classic token**：勾选 `public_repo`

### 运行项目
使用 Xcode 打开 `octocat.xcodeproj`，选择目标设备或模拟器后直接运行即可。

## 项目结构

```text
octocat/
├── MyApp.swift
├── ContentView.swift
├── Models/
│   ├── FeedCategory.swift
│   ├── FollowingActivity.swift
│   ├── GitHubUser.swift
│   ├── LanguageColor.swift
│   └── Repository.swift
├── Services/
│   ├── AppEnvironment.swift
│   ├── AppearanceStore.swift
│   ├── BrowsingHistoryStore.swift
│   ├── GitHubAPIService.swift
│   ├── ProfileCoverStore.swift
│   └── StarStore.swift
├── ViewModels/
│   ├── FeedViewModel.swift
│   ├── ProfileViewModel.swift
│   ├── RankingViewModel.swift
│   └── UserProfileViewModel.swift
└── Views/
    ├── Components/
    │   ├── FlowLayout.swift
    │   ├── RepoCoverView.swift
    │   ├── RepoStarButton.swift
    │   ├── RepositoryGrid.swift
    │   └── SkeletonCardView.swift
    ├── Detail/
    │   ├── MarkdownDocument.swift
    │   ├── MarkdownView.swift
    │   └── RepoDetailView.swift
    ├── Feed/
    │   ├── FeedView.swift
    │   └── RepoCardView.swift
    ├── Profile/
    │   ├── BrowsingHistoryView.swift
    │   ├── ProfileCoverPickerSheet.swift
    │   ├── ProfileView.swift
    │   └── UserProfileView.swift
    └── Ranking/
        └── RankingView.swift
```

## 技术栈
- **UI 框架**：SwiftUI（零第三方依赖）
- **状态管理**：Observation（`@Observable`）
- **异步并发**：Swift Concurrency（`async/await`、`TaskGroup`）
- **网络接口**：GitHub REST API（`2022-11-28`）

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。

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

使用原生 SwiftUI 打造的 GitHub 开源发现客户端（零第三方依赖），借鉴小红书的双列瀑布流与沉浸式交互，让你轻松滑动发现有趣的项目、追踪关注的开发者最近更新的项目，并顺手阅读 README 与管理 Star。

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
- **关注**：按最近推送时间展示关注的开发者的原创仓库。点击头像筛选个人项目，再次点击恢复全部。

### 热榜
- 展示 **近 7 天** / **近 30 天** 内新建的高星项目 Top 20，支持 Top 3 视觉层级与下拉刷新。

### 仓库详情 & 发布者主页
- **详情页**：原生渲染 README，支持切换仓库内的 Markdown 文档、复制仓库全名、分享链接，以及在底部操作 Star、Watch 和 Fork。
- **发布者主页**：点击卡片底部、热榜行或详情页顶部的发布者头像/昵称即可进入个人或组织主页，查看公开仓库与动态。个人主页还会展示公开的 Star 列表。

### 我 & 侧边栏
- **沉浸式个人主页**：支持自定义封面（内置 5 套哑光预设或从相册选取），展示获 Star 数（为 0 时自动隐藏）、我的仓库、Star 列表和公开动态。
- **侧边栏**：
  - **浏览记录**：自动保存最近打开的 50 个仓库，支持一键清空。
  - **外观模式**：行内即时切换「跟随系统 / 浅色 / 深色」。
  - **清除缓存**：显示本地缓存大小，确认后清理浏览记录、网络响应缓存和仓库更新日期缓存（不影响已保存的 Star 与封面设置）。

### 体验细节
- 全应用页面与 Tab 切换采用统一骨架屏过渡，无冗余加载文案。
- 原生适配浅色 / 深色模式与多平台编译（iOS / macOS）。

## 快速开始

### 运行应用

使用 Xcode 27.3 打开 `octocat.xcodeproj`，选择 `octocat` Scheme 和目标设备。项目的最低部署版本为 iOS 27.2.1、macOS 27.2.1 和 visionOS 27.3。真机运行时按需选择自己的签名团队。

### 临时使用 `.env` 登录

本地 Debug 构建会读取项目根目录的 `.env`。已有这个文件时，直接用 Xcode 重新运行即可，无需修改 Scheme。

首次克隆后，在仓库根目录创建本地配置文件，已有文件会保留。

```sh
cp -n .env.example .env
```

在 `.env` 中填写 `GITHUB_TOKEN`，值为自己的 GitHub Personal Access Token。修改后重新构建并运行。Token 可用于查看关注和个人资料、同步 Star，以及执行授权范围内的 Watch 和 Fork 操作。

应用优先使用 `.env` 中的 Token，留空时会尝试读取同名启动环境变量。两者都为空时进入匿名模式，Star 仅保存在本机。

`.env` 已被 Git 忽略。Debug 应用包内含该文件，请勿分发含个人 Token 的调试包。Release 构建会排除 `.env`。

### 数据范围

- 关注头像栏最多加载 100 人。综合列表取前 50 人各自最近推送的 20 个仓库，排除 Fork、去重后最多显示 120 个。单人筛选从该用户最近推送的 100 个仓库中筛选。
- 主页展示最近更新的 100 个仓库。个人公开 Star 最多显示 30 个，登录账号同步最近 500 个 Star。列表中的数字表示已加载的数量。
- 获 Star 数优先按公开仓库分页统计。超过 1,000 个仓库时使用首批仓库和高星搜索结果中较大的合计值。统计不完整时会标注「部分」。

### 运行离线测试

在仓库根目录使用 Xcode 的 Swift 工具链执行以下命令。

```sh
swift test
```

测试使用临时网络会话和模拟响应，无需 GitHub 账号。SwiftPM 只构建业务逻辑与测试，应用和图标仍由 Xcode 工程构建。

## 项目结构

- `octocat/Models` 定义仓库、账号、动态和频道等数据模型。
- `octocat/Services` 处理 GitHub API、Star、Watch、Fork、浏览记录和本机偏好。
- `octocat/ViewModels` 管理发现、关注、热榜和主页状态。当前账号和公开主页共用 `ProfileViewModel`。
- `octocat/Views` 包含 SwiftUI 页面、复用组件和 Markdown 解析器。
- `Tests` 包含网络、状态管理和 Markdown 解析的回归测试。

## 技术栈
- **UI 框架**：SwiftUI（零第三方依赖）
- **状态管理**：Observation（`@Observable`）
- **异步并发**：Swift Concurrency（`async/await`、`TaskGroup`）
- **网络接口**：GitHub REST API（`2022-11-28`）

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。

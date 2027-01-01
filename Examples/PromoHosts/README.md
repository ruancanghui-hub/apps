# 「更多作品」双入口联调

## 离线单文件

双击 [更多作品双入口演示](../../dist/更多作品-双入口演示.html) 即可体验，不需安装 Node.js。页面内的内容、图标和动效都打包在一个文件中。文件随本地交付提供，Git 仓库不跟踪 dist 目录。

更新 H5 后，在工程根目录执行 `node Examples/PromoHosts/build.cjs` 重新生成。脚本通过临时回环地址读取本机虚拟图标，内联到独立 HTML 中，完成后自动关闭服务。打开生成的 HTML 时不请求网络资源。

## 本机试用

在仓库根目录执行下方命令。需要 Node.js 18 或更高版本，演示本身只用内置模块。

```sh
node Examples/PromoHosts/serve.cjs
```

打开终端输出的 `http://127.0.0.1:<随机端口>/hosts/`。关闭时按 Control+C。这个进程只监听本机，页面复用 [H5 源文件](../../Sources/AppShelf/PromoSite/) 和 [测试数据](../../Tests/PromoWeb/fixture.cjs)，站点与虚拟目录都在内存中。无需绑定域名、上传图标或填写令牌。

1. 在游戏主菜单点两次苹果，在工具首页写一条待办。
2. 点果园蛇蛇的「更多作品」。首栏是游戏，当前游戏不在列表。点击「查看商店」只提示预览，点左上角返回。
3. 进入 LessDo 的「更多作品」。首栏是应用，LessDo 不在列表。返回后检查苹果数量和待办。
4. 点「加入星狐弹弹」，再次从两个入口打开。新品出现在两边的游戏栏，两个固定链接保持原样。
5. 切换 Android 再试。重新加载整个演示页后，苹果数量、草稿和新品设置都会重置。

浏览器用对话框模拟系统浏览器。每次点入口才创建页面，关闭时保留原宿主视图。演示内的素材和下载地址仅用于测试，商店与邮件操作均已拦截。线上停用、回滚、指针变更及异常请求由发布器和 [H5 测试](../../Tests/PromoWeb/) 另行验证。

## 接入自己的应用

先在 Mac 互推中心登记来源、位置、市场和渠道，复制对应的固定 HTTPS 链接。下面的 `fixedEntry` 代表该链接常量。应用名、路径、账号或用户信息都无需拼入地址。每个客户端内只保存自己的链接。不要把示例的 `orchard`、`lessdo`、本机端口或测试数据写入正式安装包。

### iOS

把 [MoreWorksButton.swift](MoreWorksButton.swift) 加入 App target，在现有游戏菜单或工具首页插入这个 SwiftUI 组件。目标版本 iOS 16 或更高。

```swift
MoreWorksButton(entry: fixedEntry)
    .buttonStyle(.bordered)
```

使用系统 Safari 视图。用户关闭后回到原界面，首次加载失败时可以选择用浏览器打开。游戏状态和编辑器内容由宿主持有，避免在菜单的 `onAppear` 中无条件重建。

### Android

将 [MoreWorks.kt](MoreWorks.kt) 加入 Android 应用模块，调整包名并引入 AndroidX Browser。示例编译使用 `implementation("androidx.browser:browser:1.8.0")`。在 Activity 的现有菜单或首页布置「更多作品」按钮，保留至少 48 dp 的触控空间。在 `setContentView` 后绑定。

```kotlin
bindMoreWorks(findViewById(R.id.more_works), fixedEntry)
```

点击时打开系统浏览器标签页。设备无法处理时尝试同一地址的浏览器 Intent。两种方式都失败会提示用户并保留当前页。宿主仍需通过原有存档、SavedStateHandle 或自己的本地存储处理进程回收和页面重建。

## 回归

在有 Playwright 和 Chromium 的 Node.js 环境运行自动测试。若使用已安装的 Chrome，可给命令添加 `BROWSER_CHANNEL=chrome`。设置 `PREVIEW_DIR` 为已有目录可额外输出三张截图。

```sh
node Examples/PromoHosts/check.cjs
node Examples/PromoHosts/check.cjs --offline
```

测试覆盖两个入口、两种渠道、新增前后共八次打开和返回，检查启动时不加载 H5、渠道和来源、作品顺序、商店拦截、游戏进度及文本保留。切换到窄屏后同步检查横向溢出与减少动态效果模式。

在真实客户端发版前，仍需用实际设备验证链接、分级、商店详情、系统返回和弱网恢复，并在应用架登记首个通过验证的客户端版本与入口位置。

# Glass Views

悬浮圆按钮 + 一键给任意视图铺液态玻璃的越狱插件（iOS 15+，rootless / arm64）。

点按钮弹出菜单 → 「拾取视图」→ 直接点屏幕上的任意控件，就会把这个控件的类名写进**全局规则**并立刻铺上 [LiquidGlass](https://repo.nya.lol/) 的玻璃。

## 为什么重写

原来的 `com.lgyz.pro`（liquidasscustom）在 iOS 16 上有两个结构性毛病：

1. 菜单是"创建型"的：每次点按钮都新建一个菜单视图，旧的没被回收；iOS 16 上 window 层级和控制器生命周期变化后，新菜单盖在旧菜单上，点关闭只关掉最上面那层，看起来就是"菜单越点越多、关不掉"。
2. 规则按应用分开存：设置里的"全局 View"其实没有被任何 App 读到，每个 App 各自有一份空列表，所以看起来"加了没用"。

这一版把两件事都从根上改了：

- **只有一个窗口、一个按钮、一个菜单**（`GVWindow` / `GVButton` / `GVMenuView` 各一个静态实例），菜单是 toggle：再点按钮、点背景、点"关闭菜单"都会走同一个 `dismiss`，并且 `dismiss` 先清静态指针再移除视图，不可能出现叠层。
- **规则只有一份**，存在 `com.lgyz.glassviews` 域的 `rules` 数组里，所有 App（以及 SpringBoard）共用，设置页改的就是这一份。

## 用法

1. 先装 LiquidGlass（源 `https://repo.nya.lol/`，包名 `com.nya.liquidglass`）
2. 装本插件，respring
3. 屏幕上出现半透明圆按钮：拖动可以换位置（位置会记住）
4. 点按钮 → 「拾取视图（点哪铺哪）」→ 点你想加玻璃的控件
5. 规则会显示在菜单的「全局规则：N 条」和支持的删除里；设置 → Glass Views 也能加/删类名

## 结构

```
GlassViews.xm              # 主 tweak：窗口/按钮/菜单/拾取/铺玻璃
GlassViewsPrefs/           # 设置 bundle（PSListController）
layout/.../Preferences     # PreferenceLoader 入口
```

玻璃渲染走 LiquidGlass 的私有类 `LGGlassView` + `LGGlassEffect`（运行时探测，没装就静默跳过，不会崩）。

## 构建

```bash
export THEOS=~/theos
make package
```

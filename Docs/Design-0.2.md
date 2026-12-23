# NestIsland 0.2 · 刘海播放器和负载显示

## 开源项目对照

| 参考实现 | 阅读源码时关注的做法 | NestIsland 的选择 |
| --- | --- | --- |
| [Boring Notch · MusicVisualizer](https://github.com/TheBoredTeam/boring.notch/blob/b7611bbf32c627a3427408fc142486900d71a23f/boringNotch/components/Music/MusicVisualizer.swift) | 用播放状态控制条形动画 | 默认只在播放时动，暂停收成短线。把「播放动画」标在展开面板上。 |
| [TopNotch · Waveform](https://github.com/techuila/top-notch/blob/5a9d171ee719c2f87c395bbe04b66f11a83637be/Sources/PaneMusic/Waveform.swift) | 按时间生成起伏，不必先授权音频采集 | 收起时显示六条短柱，展开时显示四十条。图形以中线为轴，和从底部生长的 CPU 柱图区分。 |
| [Atoll · AudioTap](https://github.com/Atoll-Labs/Atoll/blob/dcef866adbf7451aa3f9367dd7d6f15969fc8b50/DynamicIsland/audio/AudioTap.swift) | 通过 Core Audio 读取播放器进程的音频 | 实时音量单独选择。只处理播放器进程的音量包络，暂停、离开声波、隐藏时释放。无信号时保留播放动画并提示。 |
| [Lyrimuse · 网易云匹配](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/neteaselocal.go) | 利用本机客户端数据确定歌曲身份 | 精确查当前曲名，再核对歌手和时长，使用歌曲编号向网易云请求同步歌词。无匹配时不猜相近歌曲。 |
| [Lyrimuse · NotchLyricsView](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse/Sources/lyrimuse/UI/NotchLyricsView.swift) | 分离歌词显示与高频更新 | 当前句独立更新，不重绘整个面板。从 0.2.1 起，收起时把文字放到摄像头右侧，展开后放回封面和进度下方。 |

表内链接固定到本次对照的源码版本。这些项目用于比较交互和技术方案。播放器事件适配器继续使用项目已有的 [mediaremote-adapter](../Vendor/MediaRemoteAdapter/LICENSE)。

## 显示规则

- 概览保留相同层级的播放卡、三段模式选择和资源卡。标题栏给摄像头留空。资源卡标题和开关上下对齐，CPU 读数与趋势来自同一份采样。
- 「收起时显示占比」只控制左侧 CPU 数字。允许数字与封面并排出现。「显示兔子」等开关独立控制右侧负载样式，声波与动物可同时显示。都关闭且没有音乐或暂存内容时，保留刘海悬停入口。
- 标准展示封面、歌名、歌手和进度。声波增加播放动画或音量。歌词收起时只占一行。预先按字宽分段，根据当前句与下一句的时间戳估算切段时机，暂停保留位置。找不到歌词时，收起显示歌名，展开说明原因，可点击重试。无歌时三种模式都不占用额外高度。
- 模式记在本机。首次升级沿用标准模式。只有切到歌词才开始匹配，网易云请求携带曲目 ID。允许 LRCLIB 补充歌词后，找不到网易云歌词或使用其他播放器时会把歌名、歌手发给 LRCLIB。两处网络服务都可能没有匹配结果。应用最多在内存中缓存 24 首，切歌时丢弃迟到的请求结果。
- 0.2.3 起使用 [RunCat Runner Gallery](https://github.com/runcat-dev/RunnerGallery) 中 Takuto Nakamura（Kyome22）提供的五套原始单色动画。设置页以每秒 10 帧预览，岛上按最近三次 CPU 平均值调速。素材按 [Apache-2.0](../Vendor/RunnerGallery/LICENSE) 分发。

## 界面样例

以下为本机渲染测试，曲目、歌词和部分 CPU 历史为示例数据。

![关闭收起占比时的概览](Overview.png)

![收起时的同步歌词](CompactLyrics.png)

![带播放动画的播放器](Wave.png)

## 后续优先级

1. 在网易云和 QQ 音乐分别验证切歌、拖进度、浏览器抢占媒体焦点和音频输出设备切换。优先解决错歌、错句、失去响应。
2. 长句在展开时可读完整文字，支持按歌曲调整时间偏移。当前长句会缩小或截断，鼠标悬停在展开的歌词上可看原文。
3. 实测标准、歌词、声波各自的 CPU 和能耗，再决定是否进一步降低刷新频率。当前播放动画上限每秒 18 帧，歌词约每 160 毫秒检查一次，暂停后停止推进。

![经典猫、兔子、柴犬、柯基、狐狸动作预览](Runners.gif)

# 歌词匹配与回归测试

## 0.2.16 补查本地同曲编号

普通队列、私人漫游当前项和只读曲库同时识别 artists / album / duration 与 ar / al / dt 字段。主编号没有同步正文时，最多按本地记录再试两个不同的编号。备用项要求歌名及版本标记一致、歌手集合完全一致、双方提供相同专辑，时长与播放器给出的整秒值相差不超过 0.75 秒。缺专辑时跳过补查。网络失败、主编号明确标记纯音乐、已有正文时均不查备用编号。备用项的纯音乐标记不能覆盖主编号的状态。LRCLIB 仍需单独开启。

这些条件用于降低错配风险，无法证明两个编号的录音相同，也不能解决播放器未上报曲目信息的问题。使用合成记录和模拟响应验证，未测量实际曲库覆盖率。

## 0.2.11 对照记录

对照 [Lyrimuse 的 aec5407 源码](https://github.com/Yudaotor/lyrimuse/tree/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine)，检查 NestIsland 0.2.10 的曲目识别、候选选择和单行显示。下表按用户能看到的现象归类。对照的是实现思路，两款应用没有共用运行时，也没有把 Lyrimuse 当作歌词服务。

| 现象 | 对照依据 | NestIsland 0.2.11 的处理 |
| --- | --- | --- |
| 普通歌单能显示，私人漫游有时认不到歌 | [漫游队列结构和两份队列的新旧顺序](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/neteasefm.go#L17-L56) | 优先检查更新较近的文件。普通队列读取 list 中的 track，漫游只验证 queue 中 currentIndex 指向的歌曲。未匹配再查另一份队列和本地曲库。不会预取后续歌曲。 |
| 播放队列能认歌，回查曲库却失败 | [本地曲库匹配](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/neteaselocal.go#L301-L328) | 只读 SQLite 连接使用与队列相同的歌名比较规则，忽略大小写、空白和全半角差异，保留 Live、Remix 等版本标记。 |
| 出现另一版的歌词，或被另一个版本误判为纯音乐 | [LRCLIB 候选选择](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/lrclib.go#L590-L627) | 不再取第一条有时间轴的结果。双方都提供专辑且名字冲突时拒绝，合唱名单允许一方是另一方的子集。通过筛选后，依次优先专辑相符、歌手齐全、时长差小的候选，时长差仍须小于 3 秒。 |
| 全曲停在作曲署名，或纯音乐提示取决于最后一行 | [占位与署名](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/netease.go#L515-L542)及[网易云响应字段](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/netease.go#L1163-L1184) | 仅含常见署名、暂无歌词占位的结果允许继续查找，不能据此推断纯音乐。结合 pureMusic、nolyric 和整行纯音乐提示判断。存在实际同步正文时优先显示正文。 |
| 歌词缺字、露出尖括号时间码，或间奏残留上一句 | [逐字 LRC 的两种写法](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/wordtimedlrc.go#L11-L19) | 合并行内逐字片段，保留行首多时间戳对应的重复句。有空时间戳时结束前一句并显示曲名，同一时刻若有文字则优先显示文字。仍按行同步，长句按时间分段。 |

## 在 NestIsland 内另查到的问题

- 关闭 LRCLIB 后，切回同一首歌可能重新显示旧的外部歌词。现在开关变化时取消旧请求并清空内存缓存，手动重试也会移除该曲的旧结果。
- 歌名和歌手里的加号可能被服务端当作空格。查询参数将加号编码为 %2B。曲目时长缺失时无法核对候选，先等待播放器提供时长。

## 验证范围

对 0.2.10 工作区快照和 0.2.11 运行相同的 17 个合成样例。旧版通过 1 项，新版通过 17 项。样例专门针对可疑边界挑选，不能据此推算曲库覆盖率。

| 用例组 | 旧版通过 | 新版通过 |
| --- | ---: | ---: |
| 曲库歌名、队列专辑冲突、私人漫游 | 0/3 | 3/3 |
| pureMusic、仅署名、空占位、标记与正文冲突、纯音乐提示后跟署名 | 0/5 | 5/5 |
| 尖括号逐字、方括号逐字、重复句、间奏空行 | 1/4 | 4/4 |
| LRCLIB 的专辑、合唱、时长、错误纯音乐标记、署名候选 | 0/5 | 5/5 |

运行 `./build.sh test` 可执行 [checkLyricSources](../Sources/Checks.swift) 等回归测试。额外覆盖队列过期、无效下标、关闭补充来源、取消请求、加号转义和相同时间戳的空行。歌词测试使用临时数据库、模拟队列和合成响应。

## 0.2.11 当时的边界

1. 本地队列用于识别歌曲 ID，仍需要在线取得歌词。网易云同一录音有多个 ID 时，当前 ID 可能没挂歌词。[Lyrimuse 在特定条件下尝试其他条目](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/netease.go#L1214-L1233)。本版没有自动跨 ID 搜索，避免把现场版、翻唱或混音版套到原曲。
2. 严格校验专辑可减少串歌，也会漏掉部分单曲版、合辑版或中英文专辑别名。专辑缺失时无法完全分辨近似版本。下一步优先用真实失败样本验证这些情形。
3. [Lyrimuse 的多来源时间轴判定](https://github.com/Yudaotor/lyrimuse/blob/aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb/lyrimuse-engine/lyrictimelineoffset.go#L12-L20)需要多个候选互相参照。当前仍按选中来源的时间戳及 offset 显示，源时间轴整体偏移时不会自动校准。尚未加入逐字高亮或新的联网来源。
4. 播放器未上报曲名、歌手或时长时，不能只凭磁盘上的旧队列判断正在播放什么。没有播放信息与已经认歌但缺同步歌词，需要分别排查。

# Spk 个人用户词典（Personal Dictionary）需求文档

> 状态：草案（待产品评审） · 范围：个人词典管理、手动纠错学习、学习回显与撤销、识别/精炼偏置、导入导出
> 本阶段只输出需求与技术方案，不含功能编码。文中开源实现均基于对应仓库真实代码阅读整理（调研日期：2026-12-23）。

---

## 1. 背景、目标与 Spk 现状

### 1.1 目标
让词典成为一个**完备、大型的个人语言记忆系统**，而不仅是一个逗号分隔的文本框：
1. **手动录入与管理**：支持批量/单条录入词汇、编辑、搜索、启停、删除、导入导出。
2. **手动纠错学习**：语音听写完成后文字插入目标应用（如聊天框、备忘录），用户手动改掉听错的字词（例如「你看什么呢」→「你看啥呢」，或「艾瑞恩」→「Arion」），Spk 能感知这次修改并学会它。
3. **提示回显 + 可撤销**：学习到内容添加进词典时，明确给出视觉回显（Toast 提示记住了什么），并提供一键**撤销**，防止误学污染后续输入。

### 1.2 Spk 现状盘点（为什么现在不够用）
基于当前代码库实际核查：
- **数据结构过于简单**：词汇只存在 `SettingsManager.customVocabulary` 一个字符串里（逗号/分号分隔），存放在 `~/.config/spk/config.yaml`（`SettingsManager.swift`）。
- **唯一的生效点非常窄**：`RecordingCoordinator.handleFinal` 调用 `TranscriptCleanup.apply` → `DictionaryCorrection.correctFirstLetterMisses`。该函数借鉴自 Yap，规则极保守：**仅对长度 ≥4 的单个英文单词做首字母替换**（如 `brigade` → `Frigade`）。对中文、短语、多字母拼写错误（如 `Aron` → `Arion`）完全不生效。
- **没有真正喂给识别模型做偏置**：`AppleSpeechProvider.swift` 创建 `SFSpeechAudioBufferRecognitionRequest` 时**未设置 `contextualStrings`**；WhisperKit 转写未传初始提示词；`LLMManager.refineText` 的 prompt 中也没有注入用户词汇。词表并没有在最该起作用的地方发挥作用。
- **没有管理界面**：仅在「语音识别」设置页有一行文本输入框，无法逐条查看、编辑、启停或搜索。

---

## 2. 开源与商业方案调研（GitHub 别人怎么做的）

### 2.1 横向对比

| 项目 | Stars / 技术栈 | 词典模型 | 手动录入 | 纠错学习（改字监听） | 确认 / 回显与撤销 | 导入导出 | 最值得借鉴的点 |
|---|---|---|---|---|---|---|---|
| [VoiceInk](https://github.com/Beingpax/VoiceInk) | ~7.4k ★ · Swift / SwiftData | **双模型分离**：Vocabulary（偏置词表）+ Word Replacements（替换规则，多原词→一目标） | 录入条 + 逗号分隔多变体 + 编辑面板 + 全局 Quick Add 面板 | **完整 AutoLearn 子系统**：粘贴后 AX 锚定插入区间 → 监听编辑（60s 窗口）→ Diff 提取 → 本地/AI 过滤 | **非激活悬浮确认卡**（10s 倒计时自动放弃，不抢焦点） | 文件导入预览 Sheet + 导出（CSV/JSON） | 最贴近需求的完整工程范本：锚定区间、会话生命周期、防误学规则、非激活面板 |
| [Wispr Flow](https://wisprflow.ai/features)（商业标杆，官方文档） | 闭源 | Word（词条）与 Correction（拼写纠正对）二合一字段；另有独立 Snippets（语音片段） | 单字段切换「纠正拼写」，60 字上限；去重/升级逻辑清晰 | 自动学习拼写纠正（官方说明：纠正拼写后自动加入个人词典） | 自动加入后给提示可管理；词典列表用 ✨ 标记「Flow 自动学到」 | 团队/个人词典同步 | 替换匹配细则（整词、撇号保护、大小写保留、最长优先）；「✨ 学到」来源标记 |
| [Handy](https://github.com/cjpais/Handy) | ~43.6k ★ · Rust / Tauri | `custom_words` 词表 + 替换匹配 | 输入框录入（≤50 字符、去重、过滤 `<>"'`、**处理中文输入法合成态 Enter**） | 不做改字监听，靠模糊匹配纠正 | 重复添加给通知提示 | 无重型导入面板 | 把词表喂给 Whisper `initial_prompt` 偏置 + 后处理 **Levenshtein 阈值匹配**（默认 `0.18`） |
| [OpenWhispr](https://github.com/OpenWhispr/openwhispr) | ~14k ★ · JS / Electron（含移动包） | 个人词典 + 团队共享词典 + Snippets 分离 | 添加输入条（支持批量与目标词表切换、导入菜单） | `correctionLearner.ts` 本地提取纠错并加入词表 | 添加失败回填输入框；Toast 监听器模式 | 支持导入 | **轻量纯本地纠错学习算法**：用词级集合差 + Levenshtein 距离比 `<0.65` 找出「被改掉的原词 → 新写的词」 |
| [Yap](https://github.com/FrigadeHQ/yap) | ~494 ★ · Swift | 纯 Vocabulary 词表（`UserDefaults` JSON 数组） | 简洁列表录入 | 不做改字监听 | 无 | 无 | 理念明确：词表应作为 `contextualStrings` **偏置识别模型**，而非盲目替换文本 |

### 2.2 VoiceInk 的 AutoLearn 工程细节（重点拆解）
代码位置：`VoiceInk/Features/Dictionary/`（[`AutoLearn`](https://github.com/Beingpax/VoiceInk/tree/main/VoiceInk/Features/Dictionary/AutoLearn) 与 [`Views`](https://github.com/Beingpax/VoiceInk/tree/main/VoiceInk/Features/Dictionary/Views)）。

**（1）概念分离（值得直接借鉴）**
在 `DictionarySettingsView.swift` 中明确写了职责边界：
> "Word Replacements run after transcription. Vocabulary helps supported transcription models and AI enhancement recognize names, technical terms, and unique spellings."

即：
- **Vocabulary（词表/偏置词）**：告诉识别模型和 AI 这些专有名词的正确写法，让它们优先听懂、优先输出。
- **Word Replacements（替换规则）**：转录完成后执行的确定性替换规则，一条规则支持 `originalText`（逗号分隔的多个错误变体，如 `Aron, Aeron`）→ 一个 `replacementText`（如 `Arion`）。

**（2）粘贴锚点与编辑监听（`AutoLearnAXRuntime.swift`）**
- 每次粘贴完成时生成 `AutoLearnPasteToken`（UUID 会话标识），读取目标 App（`processID`）的 `AXFocusedUIElement` 文本值与选区 `AXSelectedTextRange`，结合「粘贴后光标位置」反推出**本次插入的文本区间 `pastedRange`**，保存 `baselineFieldText`、`pastedText`。
- **只看插入区间内的变化**（`regionIsIntact`）：如果用户把整段话删了重打、或把话发出去后输入框清空了，立即结束会话，不拿去学。
- **严格限制系统开销与安全**：每次读 AX 都设置 `AXUIElementSetMessagingTimeout`（0.1–0.2 秒），防止目标 App（如卡死的 Electron）把 Spk 卡死；明确跳过 Spk 自身进程、空文本、超长文本（上限 12,000 字符）。
- **观察窗口与防抖（`AutoLearnLimits`）**：
  - 观察时长 **60 秒**（`observationDurationNanoseconds`）；
  - 编辑定稿防抖 **0.25 秒**（`minimumSettledEditSeconds`，避免用户还在敲一半字就被截取）；
  - 焦点切换宽限 **250ms**（允许点击确认按钮或短暂切窗，不立即杀死会话）；
  - **Return / 发送即提交（`committing: true`）**：聊天软件里按回车把话发出去，立刻读最后一次文本并结束监听——大量纠错就发生在按下发送前的一瞬。
  - 对比前只做**比较级归一化**（统一换行符、NBSP 不换行空格转普通空格、去零宽字符、Unicode NFC），不改动字段原文。

**（3）Diff 候选提取与防误学（`CorrectionDiffEngine.swift`、`AutoLearnLocalReviewer.swift`）**
- 将原文与改后文本切成「词 + 分隔符 / 单字（中文等无空格文字）」片段，计算差异块 `hunk`；**只取上下文做候选，绝不拿整句话**（上下文每侧保留 3 个词用于判断语义，不写入规则）。
- **拒绝整段重写**（`keepsMostWords`）：保留的原有词/字比例过低时直接放弃学习，因为用户是在重写句子而不是纠正错词。
- **长度与词数上限**：候选 ≤ 3 个词、≤ 64 字符；无空格文字（中文/日文）单独设上限（`maximumUnspacedCandidateCharacters = 32`）；不含控制字符或换行。
- **本地启发式过滤（非常关键）**：纯英文功能词/虚词不单独学（`a, the, is, are, and, to, ...`）；排除纯词形变形（`child/children`、`run/runs`、`went/go` 等不规则变化表 + 常见后缀规则）；排除口语缩写展开（`wanna → want to`）。还支持设置「最低重复次数阈值」，同一纠错被观察到多次才提案，过滤手滑错字。

**（4）确认提示 UI（`AutoLearnSuggestionController.swift` / `Content`）**
- 窗口是一个 **`NSPanel`（`[.borderless, .nonactivatingPanel]`，`.floating` 层级）**，设置 `becomesKeyOnlyIfNeeded = true` 并用 `orderFrontRegardless()` 展示——**全程不抢用户正在打字的键盘焦点**。
- 内容：标题 `"Learn this correction?"`、上方灰色原词、下方大号加粗目标词，右下两个按钮 `Dismiss` 与 `Add Correction`（品牌色主按钮）。
- **底部 2pt 倒计时进度条**：默认 **10 秒**自动消失，**超时默认视为「不学习」（Dismiss）**——宁可漏学，不可误学。

**（5）写入安全（`WordReplacementStore.swift`）**
- 冲突检测：同一个源词若已映射到不同目标，抛 `conflictingReplacement` 错误并在提示卡上内联展示，**绝不静默覆盖已有规则**。
- 环检测（`wouldCreateCycle`）：防止 `A→B` 又加 `B→A` 导致死循环替换。
- SwiftData 事务写入，部分失败整体回滚。

### 2.3 Wispr Flow 的替换规则细则与词典模型（官方文档参考）
来源：[Teach Flow your words with the dictionary](https://docs.wisprflow.ai/articles/4052411709-teach-flow-your-words-with-the-dictionary)、[Features](https://wisprflow.ai/features)。

其替换匹配规则非常成熟，非常适合直接写进 Spk 的替换引擎规格：
1. **整词匹配（英文）**：`Don → Dawn` 只替换独立的 `Don`，**不替换 `don't`、`can't`、`won't`、`isn't`**（无论大小写、无论直引号 `'` 还是弯引号 `’`）。
2. **所有格（撇号 `'s`）正确继承**：`John → Bob` 会把 `John's car` 变成 `Bob's car`（不能把整段撇号匹配进去导致 `'s` 丢失）。
3. **反向情况允许**：如果规则原词本身就是缩写（如 `don't → do not`），则正常匹配。
4. **大小写策略**：匹配时**忽略大小写**（`koolify`/`Koolify`/`KOOLIFY` 都能命中），但替换后**保留存储的目标词大小写与标点**。
5. **重叠时最长优先**：短语规则优先于其中的单词规则。
6. **长度与去重**：单词/纠正字段各限 60 字符；按去空格后归一化键查重，已有普通词条可原地升级为纠正规则，而不是重复新增。

### 2.4 其他项目的两个精巧设计
- **Handy 的中文录入细节（`CustomWords.tsx`）**：输入框回车提交前判断 `isComposingKeyEvent(e.nativeEvent)`（中文拼音输入法选词阶段按 Enter 不能触发「添加词条」！）；单词清洗去掉 `<>"'` 并把连续空白折叠为一个空格；词表喂给 Whisper `initial_prompt` 做识别偏置，后处理用 **归一化 Levenshtein 距离阈值（默认 `0.18`，0.0–1.0 滑杆可调）**做保守纠正。
- **OpenWhispr 的轻量学习算法（`correctionLearner.ts`）**：不构建完整 AST Diff，而是提取原文消失的词 `removedWords` 与改后新出现的词 `addedWords`，对长度 ≥3 且不在已有词表中的 `addedWords`，找编辑距离比例 `dist / maxLen < 0.65` 最近的 `removedWord` 配对——**然后把正确的新词加入词表做偏置**（偏置思路，降低硬替换误伤面）。

---

## 3. Spk 方案核心设计：三个概念分清 + 一个痛点正面回答

### 3.1 正面回答你举的例子：「你看什么呢 → 你看啥呢」
用户在需求里给了一个非常典型的例子。这里有一个**必须小心的产品陷阱**：
- 「Aron → Arion」「艾瑞恩 → 阿利恩」属于**专名/拼写纠错**，学成固定替换规则（或词汇）几乎总是对的。
- 「什么呢 → 啥呢」「不知道 → 不晓得」属于**语气与用词偏好**。如果无脑学成正则硬替换 `什么呢 → 啥呢`，以后你在微信里打「你在想什么呢？」都会变成「你在想啥呢？」——**这往往不是用户想要的**。

**我们的对策：区分「替换规则」「词汇表」「表达偏好」三种学习去向**，让用户看得见、选得准，并且可以撤销：
1. **替换规则（Replacement）**：识别后执行的确定性替换。适合专名、产品名、固定错误拼写（`Aron → Arion`）。
2. **词汇表（Vocabulary）**：喂给 ASR 和 LLM 的「认识并偏好这些写法」词表，不做盲目文本替换。适合人名、术语、英文缩写。
3. **表达偏好（Style Preference，可选轻量实现）**：不是字符串硬替换，而是作为**提示词注入 AI 润色环节**（例如「用词偏好口语化：说话者常用『啥』替代『什么』」或词对示例）。这类规则交给 LLM 结合语境判断，不会把书面引用里的「什么呢」也机械改掉。

### 3.2 数据模型（建议独立 JSON 存储，替代 `customVocabulary` 字符串）
新建存储文件 `~/.config/spk/dictionary.json`（沿用 Spk 本地文件配置风格，与 `HistoryManager` 一致；不引入 SwiftData 重型依赖，避免现有可执行文件架构大改）。首次启动自动把 `config.yaml` 中现有的 `customVocabulary` 迁移为「词汇表」条目并保留原配置兼容。

建议模型结构：

```swift
enum DictionarySource: String, Codable { case manual, autoLearn, importFile }

struct VocabularyTerm: Codable, Identifiable {
    let id: UUID
    var term: String               // 正确拼写/术语，如 "Arion"
    var isEnabled: Bool
    var source: DictionarySource
    let createdAt: Date
    var lastLearnedEventID: UUID?   // 关联学习事件，用于精确撤销
}

struct ReplacementRule: Codable, Identifiable {
    let id: UUID
    var sources: [String]           // 一个或多个错误变体：["Aron", "Aeron"]
    var target: String              // 正确目标： "Arion"
    var isEnabled: Bool
    var source: DictionarySource
    let createdAt: Date
    var updatedAt: Date
}

struct StylePreference: Codable, Identifiable {  // 表达偏好（供 AI 润色参考）
    let id: UUID
    var exampleBefore: String       // "你看什么呢"
    var exampleAfter: String        // "你看啥呢"
    var isEnabled: Bool
    var source: DictionarySource
    let createdAt: Date
}

/// 每次学习/批量导入生成一条可撤销事件快照
struct LearningEvent: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    var summaryText: String         // 用于 Toast 回显："Arion" 或 "3 个词条"
    var addedTermIDs: [UUID]
    var addedRuleIDs: [UUID]
    var addedStyleIDs: [UUID]
    var modifiedRulesBefore: [ReplacementRule]  // 被追加变体的旧规则快照，回滚用
    var isUndone: Bool
}
```

规模与性能要求：支持至少 5,000 个词条、2,000 条替换规则；词典 JSON 读写原子化（临时文件替换），替换引擎预编译并缓存，单次转录后替换耗时 < 5ms（`isEnabled = false` 的规则直接跳过）。

---

## 4. 功能需求详述

优先级约定：**P0** = 核心闭环（首版必做），**P1** = 体验增强（紧随其后），**P2** = 进阶能力。

### F1. 手动录入与词典管理（P0）
新增独立的「词典」管理界面。入口有两个：
- 设置窗口顶部工具栏增加第 5 个标签页 **「词典」**（SF Symbol：`character.book.closed`，延续刚定好的 Blurt 绿色 grouped Form 风格，宽度可放宽至 560pt 以容纳列表）；
- 菜单栏下拉菜单「词典管理…」直接打开该页。

界面分三个子分段（顶部 Segmented Picker）：**替换规则** | **词汇表** | **学习记录与设置**（P1 再加「表达偏好」或并入学习设置）。

**手动录入需求**：
1. **替换规则录入条**：一行内依次为 `[错误写法 TextField]` →（箭头图标）`[正确写法 TextField]` + `[添加]` 按钮。错误写法支持用中英文逗号分隔多个变体（如 `Aron, Aeron` → `Arion`）。支持键盘 `Tab` 依次跳转、`Enter` 提交。
2. **词汇表录入条**：一个 `[术语/名字 TextField]` + `[添加]`（支持逗号批量粘贴多个词一次录入）。
3. **录入清洗与校验**（借鉴 Handy + Wispr Flow）：
   - 去除首尾空白，连续内部空白折叠；去除控制字符；单词/词条最大长度 **60 字符**（超长给出提示并禁止添加）。
   - **中文输入法保护**：监听输入法 marked text 状态（组合输入进行中按 Enter 不提交，等拼音上屏后再按 Enter 才添加）。
   - **大小写不敏感去重**：已存在的词条/变体给出提示（不重复插入），已有词条「无规则」时可提示升级为替换规则。
4. **列表管理**：支持关键词搜索过滤、单条启用/停用开关、行内/弹出面板编辑、删除（可撤销删除见 F3）、按添加时间/字母排序；空列表显示简洁占位说明。
5. **Quick Add 快捷添加面板（P1）**：支持在任意 App 选中一个词，按自定义快捷键弹出悬浮录入框预填选中文本，一键加入词典（参考 VoiceInk `DictionaryQuickAddPanel`）。

### F2. 手动纠错感知与学习（P0）
目标：用户在听写文字插入后手动改字（典型窗口：回车发送前、或改完停顿/切走前），Spk 可靠地捕获「原词 → 新词」。

**（1）监听会话生命周期**（借鉴 VoiceInk `AutoLearnAXRuntime` 并在 Spk 的 `RecordingCoordinator.deliver` 挂接）：
- **启动条件**：
  - 设置中「自动学习纠错」开启（默认**开启**或首次在词典页引导开启，由产品拍板，见 §6）；
  - `pasteText` 回调结果为 `.pasted`（成功粘贴进目标 App；若只是留在剪贴板则不监听）；
  - `AXIsProcessTrusted()` 为 true；目标 App 不是 Spk 自身；目标字段**不是安全输入框**（`IsSecureEventInputEnabled() == false`，且 AX 元素非 `AXSecureTextField`）。
- **锚定插入区间**：粘贴完成后读取目标 App 的 `AXFocusedUIElement` 文本值 `baselineFieldText` 与光标位置 `AXSelectedTextRange`，计算插入文本所在 `pastedRange` 并保存原始插入文本 `insertedText`。所有 `AXUIElement` 调用前设置 `AXUIElementSetMessagingTimeout(appElement, 0.2)`（最多阻塞 0.2 秒，绝不卡主线程/卡 Spk）。
- **监听手段**：优先在目标 App 注册 `AXObserver`（监听 `AXValueChanged`、`AXSelectedTextChanged`、`AXFocusedUIElementChanged`），同时对不积极发 AX 通知的 App（部分 Electron/网页输入框）开启 **0.5s 低频兜底轮询**；配合全局 `NSEvent.addMonitorForEvents`（仅观察不拦截）捕获 `Return` 键作为「提交信号（committing）」。
- **编辑定稿（Commit）触发时机**（满足其一即取当前插入区间文本做对比）：
  1. 用户按下 **Return / Enter**（聊天发送）；
  2. 输入框焦点离开目标 App 或切到别的输入框（250ms 宽限后确认）；
  3. 用户编辑停顿超过 **3 秒**且文本已稳定（适合备忘录等不会回车发送的场景）；
  4. 达到最大观察窗口 **60 秒**（在词典设置中可调：30s / 60s / 120s）。
- **会话终止（不学）条件**：
  - 插入区间整体被删除（剩余文本与原文重叠度低于 50%，用户是重写而不是改错字）；
  - 粘贴后输入框立刻被清空或发送（未做任何字符修改）；
  - 用户开始了下一次语音听写（旧会话静默关闭，不弹提示）；
  - 粘贴后未发生任何文本差异。

**（2）中英混合 Diff 与候选清洗**（针对 Spk 中英混说的场景设计，不能照搬英文分词器）：
- **切分策略**：拉丁字母/数字按「连续单词」切分；CJK 汉字按「单字」切分并保留每个 token 的字符串 Range，标点单独成 token（作为边界）。
- **差异块提取**：用 LCS / Myers 算法求差异 hunk（上限 2,048 token 防超大文本卡顿）。将相邻的连续变更合并为一个候选区间，**剔除首尾的中文/英文标点与包裹引号**（如 `“艾瑞恩”` 提取出 `艾瑞恩`，不带引号）。
- **上下文快照**：候选前后各取最多 **3 个词（或 6 个汉字）** 的上下文片段，仅用于在确认卡上展示与（可选）AI 判断，**不写入词典规则本身**。
- **本地规则过滤（默认必过）**：
  - 清洗后源文本与目标文本非空、不相同、不含换行/控制字符；
  - 拉丁：词数 ≤ 3 且字符数 ≤ 60；CJK：汉字数 ≤ 32；单侧长度比悬殊（如 1 个字改出 50 个字）直接过滤；
  - **停用词/语气词单独不学**：建立中英文停用词表（中文：`的, 了, 呢, 吗, 啊, 吧, 是, 在, 我, 你, 他, 很, 就, 都` 单独作为整体被删改时不作为词条，但 `什么呢 → 啥呢` 这类词组可作为「表达偏好」候选进入确认分支，绝不静默硬替换）；
  - **词形变形过滤（英文）**：仅大小写变化、或纯单复数/时态后缀变化（借鉴 VoiceInk 的后缀与不规则变形表）不学习。

### F3. 提示回显与可撤销（P0，核心交互）
> 对应你提供的截图：黑底胶囊 + 绿色对勾 + 「已记住 Arion」+ 右侧深灰胶囊「↶ 撤销」按钮。

学习成功后给用户反馈有两种互补方式，按置信度与是否冲突分流：

**模式 A：高置信度学习 → 自动添加 + 黑胶囊回显 Toast（默认主推）**
- **触发条件**：无冲突、通过本地过滤、属于明确专名/词组拼写纠正（例如 `Aron → Arion`），且未命中表达偏好类歧义。
- **Toast 视觉规格（严格对齐你的截图）**：
  - 容器：全圆角胶囊（Capsule），近黑实色背景（`#161614` ~ `#1D1B16`），高度约 **44–50pt**，内边距左右 `20pt`、上下 `11pt`，柔和投影 `black.opacity(0.3), radius: 16, y: 6`。
  - 左侧：绿色 `checkmark` 图标（使用品牌绿浅色变体 `#67AD82`，粗细 medium）。
  - 中间：白色/浅色文字 `已记住 Arion`（15pt medium；若词条较长截断中间或尾部，最多一行）。
  - 右侧：深灰胶囊按钮（背景 `white.opacity(0.14)`，hover 时 `0.22`），内容为 `↶ 撤销`（SF Symbol `arrow.uturn.backward` + 文字「撤销」，字号 13pt）。
- **窗口与焦点行为**：`NSPanel(styleMask: [.borderless, .nonactivatingPanel])` + `.floating` 层级 + `canJoinAllSpaces`，`ignoresMouseEvents = false`（保证「撤销」能点），**永远不 `makeKey`、不抢输入框焦点**（用户可以继续打字）。位置放在屏幕底部居中偏上（与现有听写 HUD 区域协调，若当前听写 HUD 正在显示则上移或并排避让）。
- **生命周期**：
  - 展示 **8 秒**后自动淡出；**鼠标移入 Toast 区域时暂停倒计时**，移出后继续（防止手慢点不到）；
  - 连续学到多条：合并展示（如 `已记住 Arion 等 3 项` + `[全部撤销]`）或队列依次替换（以合并+事务批量回滚最直观，推荐合并最多 5 条）。

**模式 B：有歧义 / 表达偏好 / 冲突 → 轻量确认卡（参考 VoiceInk，不自动写库）**
- **触发条件**：
  - 被判为「表达偏好」而非拼写（如 `什么呢 → 啥呢`）；
  - 源词已存在于其他替换规则中（要改目标词，属于冲突）；
  - 或用户在设置里把学习模式设为「每次先问我」。
- **确认卡形式**：同样使用**非激活悬浮 NSPanel**（位置在 Toast 同处），卡片内显示：
  - 原词与目标词（或带 3 个词的上下文片段）；
  - 按钮组：`[忽略]`、`[加入词表/偏好]`、`[记为替换规则]`（主按钮，品牌绿）；冲突时第三个按钮文案改为 `[替换原规则]`。
  - 底部 **10 秒倒计时进度条**，超时自动视为「忽略」（安全默认）。

**撤销机制设计（必须精准回滚，而不是粗暴删行）**：
- 每次学习或批量导入都生成一个 `LearningEvent`（见数据模型），Toast 的「撤销」绑定具体的 `learningEventID`（而不是「撤销最后一次全局操作」，避免连续弹出两条 Toast 时点第一个撤销错对象）。
- **撤销执行内容**：
  1. 删除该事件新增的 `VocabularyTerm` / `ReplacementRule` / `StylePreference`；
  2. 如果本次学习是**往一个已存在的替换规则里追加了一个错误变体**（例如原有 `Aeron → Arion`，这次学到 `Aron`，把 `sources` 变成了 `[Aeron, Aron]`），撤销时从 `modifiedRulesBefore` 恢复原数组，**只去掉 `Aron`，保留原有的 `Aeron → Arion` 不被误删**；
  3. 立即写入 `dictionary.json` 并重建替换缓存，下一次听写即刻生效；
  4. Toast 内容就地变为 `↶ 已撤销`（灰色文字、1 秒后淡出）；
  5. 若该词条在学习后已经被后续操作编辑过，撤销时仅移除关联部分或提示用户。
- **学习记录回溯撤销（P1）**：在「词典 → 学习记录」中列出最近 50 条自动学习事件（含时间与原→新内容），每条带「撤销」按钮，支持事后反悔。

### F4. 替换与偏置引擎：让词典真正全面生效（P0）
替换掉现在唯一的 `correctFirstLetterMisses`，形成「三层联动」：

1. **第一层：识别前偏置（让模型第一次就听对，最治本）**
   - **Apple Speech**：在 `AppleSpeechProvider.swift` 创建 `SFSpeechAudioBufferRecognitionRequest`（第 58 行附近）后设置 `request.contextualStrings = vocabularyTerms`（取启用中的词表，最多传 100 个高优先级词，避免过长稀释效果）。
   - **WhisperKit**：在 `WhisperKitModelManager.transcribe` 调用处通过 `DecodingOptions` 的 prompt tokens 注入词表拼成的短句（如 `"专有名词词汇表：Arion, Frigade, ..."`，按 token 预算截断到 ≤ 100 tokens）。
   - **云端识别（豆包/通义）**：各自 API 支持热词/上下文参数时接入；不支持时跳过并在代码注释标明。
2. **第二层：识别后确定性替换规则（Replacements）**
   - 时机：在 `TranscriptCleanup.apply`（LLM 精炼**之前**）执行，确保喂给 AI 的文本已经是纠正后的正确术语，避免 AI 又把术语改回去。
   - 匹配规则（严格采用 Wispr Flow 已验证的细则）：
     - **忽略大小写匹配，保留目标词存储的大小写**；
     - **英文整词边界**：不替换其他单词的子串；**撇号保护**：`Don → Dawn` 不影响 `don't` / `don’t`（同时兼容直弯两种撇号），`John → Bob` 将 `John's` 正确变为 `Bob's`；
     - **中文/连续短语**：直接子串匹配（中文无词边界），但整组规则按**源文本长度降序（最长优先）**匹配（如同时有 `新 Mac` 与 `Mac` 规则，优先命中长规则）；
     - **单趟替换防级联/防环**：一次扫描原文确定所有替换区间后统一替换，不做循环重扫（从算法上杜绝 `A→B` 又被 `B→C` 二次替换的级联错误，配合存储层环检测双保险）；
     - 首字母修正不再单独跑旧规则，统一归入规则引擎（旧首字母行为可由模糊偏置或用户显式规则替代）。
3. **第三层：AI 润色提示词注入（LLM system prompt）**
   - 将启用中的「词汇表」（限制 token 预算，例如最多前 200 个词 / 2,000 字符，超出取最近使用/最近添加）与启用的「表达偏好示例」注入 `LLMManager` 的 system prompt 尾部，格式简洁固定：
     - `以下专有名词请使用正确拼写（不要改成普通词）：Arion, Frigade, ...`
     - 表达偏好示例（若启用）：`用户口语风格参考（仅在自然语境中调整用词，不要生硬全局替换）：示例「你看什么呢」偏好说成「你看啥呢」`。
   - 若用户未开启 AI 优化（`isLLMEnabled == false`），跳过第三层，仅靠前两层生效。

### F5. 导入与导出（P1）
- **导出**：支持导出为 **CSV**（UTF-8 with BOM，确保 Excel 直接打开中文不乱码；列结构 `type,sources,target,enabled`，`sources` 内多变体用 `|` 分隔避免和逗号冲突）和 **JSON**（完整结构，便于备份与迁移）。
- **导入**：选择文件后弹出**导入预览页**（表格展示解析出的条目，并统计「新增 N 条 / 跳过重复 M 条 / 冲突 K 条」，冲突项允许用户选择「跳过」或「覆盖已有」）；确认后事务写入，并生成一个**批量撤销事务**——导入错了可以直接一键全部撤销（复用 F3 的 `LearningEvent` 机制）。

### F6. 隐私与安全红线（贯穿所有阶段）
1. **默认 100% 本地处理**：监听与 Diff 全在本机内存完成，学习过程**绝不触发网络请求**。
2. **绝不监听安全输入**：密码框、系统登录弹窗、终端密码输入（`IsSecureEventInputEnabled()` 为真时直接放弃当次捕获）、浏览器信用卡/密码自动填充框一律跳过。
3. **绝不全文上传 LLM**：如果后续开启可选的「AI 辅助判断纠错类型」（P2，默认关闭），只发送候选词本身及前后各 ≤3 个词的短上下文，且在设置页写明文案说明；任何情况下不发送目标输入框的完整内容。
4. **可一键总开关**：词典设置中提供「自动学习手动纠错」总开关，关闭后立即销毁进行中的所有监听会话并停止轮询。

---

## 5. 界面草图

### 5.1 学习回显与撤销 Toast（对齐参考截图）
```
┌─────────────────────────────────────────────────────┐
│                                                     │
│   ┌───────────────────────────────────────────┐     │
│   │  ✓   已记住 Arion        ┌─────────────┐  │     │
│   │   (品牌绿)               │ ↶  撤销     │  │     │
│   └─────────────────────────│ (深灰胶囊)  │──┘     │
│                             └─────────────┘         │
└─────────────────────────────────────────────────────┘
背景：近黑胶囊 (#161614)，高 46pt，不抢焦点，停留 8s（悬停暂停）
```

### 5.2 词典设置页（Blurt 风格 Grouped Form）
```
   [⚙ 通用]   [⌨ 快捷键]   [🌊 语音识别]   [🌐 API]   [📖 词典]
----------------------------------------------------------------
 词典
  ┌──────────────────────────────────────────────────────────┐
  │ [  替换规则  ]  [   词汇表   ]  [  学习记录与设置 ] (分段)│
  └──────────────────────────────────────────────────────────┘
  搜索 🔍 [ 搜索词条或变体…                                  ]
  ┌──────────────────────────────────────────────────────────┐
  │ 录入规则： [ Aron, Aeron (多个用逗号分隔) ] → [ Arion ] [添加]│
  ├──────────────────────────────────────────────────────────┤
  │ Aron, Aeron        →  Arion                    [开关] […] │
  │ -------------------------------------------------------- │
  │ 艾瑞恩, 艾利恩      →  Arion                    [开关] […] │
  └──────────────────────────────────────────────────────────┘
  导入 CSV…   导出 CSV…                         自动学习：开启

「学习记录与设置」分段内容：
  ┌──────────────────────────────────────────────────────────┐
  │ 自动学习手动纠错                                  (开关) │
  │ 观察窗口时长                           [ 60 秒       ⇕ ] │
  │ 学习确认方式     (●) 高置信自动学+撤销  ( ) 每次先确认    │
  │ 撤销窗口内合并提示                                (开关) │
  ├──────────────────────────────────────────────────────────┤
  │ 最近学习 · 2 分钟前   Aron → Arion              [ 撤销 ]   │
  └──────────────────────────────────────────────────────────┘
```

### 5.3 歧义确认卡（非激活悬浮窗，参考 VoiceInk）
```
┌──────────────────────────────────────────────────────┐
│ 检测到一处手动修改，要学习吗？                       │
│                                                      │
│ 原文：…你看【什么呢】…                               │
│ ↳ 改为：你看【啥呢】                                 │
│                                                      │
│ 这属于用词/语气偏好，直接替换可能会误改书面表达。    │
│                                                      │
│                  [ 忽略 ]  [ 加入润色偏好 ] [ 设为规则 ] │
│ ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓░░░░░░░░ (10s 倒计时自动忽略)      │
└──────────────────────────────────────────────────────┘
```

---

## 6. 分期落地建议与验收标准

### Phase 1（P0）：词典底座与「三管齐下」生效
- 范围：`dictionary.json` 模型与旧配置迁移、词典设置页（手动录入/编辑/删除/开关/搜索）、替换引擎重写 + Apple `contextualStrings` + WhisperKit prompt + LLM 提示词注入。
- 验收标准：
  1. 手动添加规则 `Aron → Arion`，听写含 `aron` 的内容在 LLM 关闭时也立即输出 `Arion`；输入 `don't` 不会被 `Don → Dawn` 类规则误伤。
  2. 添加词汇 `Frigade` 后，Apple Speech 请求 `contextualStrings` 包含该词；开启 AI 优化时 LLM system prompt 包含该词。
  3. 旧的 `customVocabulary` 配置自动迁移且原数据不丢失。

### Phase 2（P0）：纠错学习 + 回显 Toast + 精准撤销
- 范围：粘贴锚点与 AX 监听会话、中英 Diff 与本地过滤、黑胶囊「已记住 X [撤销]」Toast（含倒计时与悬停暂停）、歧义确认卡、事务回滚撤销、隐私红线（密码框不监听）。
- 验收标准（Given / When / Then）：
  1. **专名学习**：Given 自动学习开启且设置为高置信自动学，When 听写「明天和艾瑞恩对一下」插入后用户手动改成「明天和 Arion 对一下」并按回车（或停顿 3 秒），Then 屏幕底部弹出黑胶囊「✓ 已记住 Arion」+「撤销」按钮，且词典替换规则中出现该对应关系（或相关词已记入词表，由分类规则决定并在 Toast 文案区分，如「已记住拼写 Arion」）。
  2. **精准撤销**：When 用户点击 Toast 上的「撤销」，Then 词典中该次新增的词条/变体被移除、被修改的旧规则恢复原样，下一次听写同样内容不再替换；其他历史词条不受影响。
  3. **表达偏好防污染**：When 用户把「你看什么呢」改为「你看啥呢」，Then 默认**不**静默加入硬替换规则，而是弹出歧义确认卡（提供「加入润色偏好」与「设为规则」），10 秒不点自动忽略。
  4. **密码安全**：When 光标位于密码框（Secure Input 开启）时，Then Spk 完全不启动文本读取与监听。
  5. **不抢焦点与抗卡顿**：When Toast 显示期间用户连续打字，Then 所有按键直接进入目标 App；目标 App 卡死时 AX 调用在 0.2 秒内超时返回，Spk UI 不卡死。
  6. **整段重写不学**：When 用户选中粘贴的全部文字删除并重新打了一句完全不同的内容，Then 不产生学习 Toast，也不写词典。

### Phase 3（P1/P2）：导入导出、学习记录回溯、快捷添加与可选 AI Review
- 范围：CSV/JSON 预览导入与整批撤销、学习记录列表（最近 50 条）支持事后撤销、全局快捷键 Quick Add、可选的 AI 辅助判断（默认关闭、显式隐私说明）。

---

## 7. 已确认的产品决策与轻量实施范围（2026-12-23 拍板）

1. **默认学习确认方式（已确认）**：**高置信自动加入 + 黑胶囊 8 秒可撤销 Toast**（默认路径，不弹前置确认卡；鼠标悬停 Toast 暂停倒计时）。
2. **数据范围（已确认）**：**只做「替换规则 + 词汇表」两类数据，不做重，不单独建立「表达偏好」模型**。语气/用词类修改（如「你看什么呢 → 你看啥呢」）由本地停用词与词长规则直接过滤掉，不自动写入硬替换规则。若与其他规则冲突或重复，静默跳过不覆盖已有规则。
3. **管理入口（已确认）**：**设置窗口新增「词典」标签页（宽 560pt）放常用管理**（录入替换规则/词汇、搜索、启停、删除、自动学习开关与窗口时长、最近学习撤销），**菜单栏提供「打开完整词典管理器…」**打开可自由拉伸大小的独立管理窗口（含表格列、右键编辑/删除、编辑弹窗、CSV 导入导出；CSV 导入同样弹出可撤销的 Toast）。

### 轻量实现说明（与早期草案差异收敛）
- 纠错监听采用**串行后台队列 + 0.5 秒低频 AX 轮询 + 前后文本锚点定位切片**（0.15 秒 AX 消息超时），不引入全局键盘钩子或重型 AXObserver 树；按下回车发送后文本清空会触发会话安全结束，停顿 3 秒、焦点离开或超时均自动定稿。
- 「表达偏好」模型与独立的确认卡片阶段不实现，保持轻量；只保留 Toast 8 秒撤销与「最近学习记录 / 学习历史」列表内的事后撤销。

### 语义判断升级（2026-12-23 第二轮迭代）
1. **为什么引入一次 LLM 判断**：纯字符 LCS 对中文分词不可靠（例如单字 `胖→盘` 经启发式扩边会错吞相邻词「帮我」变成 `胖帮我→盘帮我`；macOS 自带 `NLTokenizer` 中文分词也会把「胖帮我」逐字切分）。因此改为**仅在检测到用户修改了插入文本时调用一次已配置的 LLM**（普通听写绝不调用，无 API Key 或请求失败时回退本地规则）。
2. **LLM 输出与硬校验**：模型返回 `{shouldLearn, source, target, kind}`：
   - `shouldLearn=false`（语气/润色改写，如「什么呢→啥呢」）→ 忽略不学；
   - `kind=rule` → 写入替换规则（`胖 → 盘`）；
   - `kind=vocab` → 写入词汇表做偏置（`Aron → Arion` 的 `Arion`），同样生成可撤销事件。
   - 本地硬校验防幻觉：`source` 必须逐字包含于原文片段、`target` 必须逐字包含于改后片段、长度 ≤60、不含换行，不满足一律拒绝并回退。
   - 设置 → 词典 → 自动学习 提供「用 AI 判断语义」开关（默认开启，不受「让 AI 优化」总开关限制，单次超时 12 秒）。
3. **单汉字替换保护**：`胖 → 盘` 这类单字中文规则在 `ReplacementEngine` 中通过 `NLTokenizer(unit: .word)` **按整词 token 匹配替换**——只替换独立的「胖」（如「胖帮我」里的），**不会误伤「胖子」「发胖」内部**。多字/英文规则继续走单趟正则（整词边界、撇号保护、最长优先、防级联）。
4. **切换设置标签页闪动修复**：`tabView(_:didSelect:)` 回调延迟到下一 run loop 测量尺寸（等 `NSTabView` 完成视图交换），并在动画期间加 0.35 秒互斥锁屏蔽 `needsLayout` 与设置变更触发的非动画 refit。

---

## 参考链接汇总
- VoiceInk 仓库与源码：https://github.com/Beingpax/VoiceInk （`VoiceInk/Features/Dictionary/` 下 `AutoLearn/`、`Views/`、`Workflows/`）
- Handy：https://github.com/cjpais/Handy （`src/components/settings/CustomWords.tsx`、`WordCorrectionThreshold.tsx`）
- OpenWhispr：https://github.com/OpenWhispr/openwhispr （`openwhispr-mobile/src/lib/correctionLearner.ts`、`src/components/dictionary/`）
- Yap：https://github.com/FrigadeHQ/yap （`Sources/Services/VocabularyStore.swift`、`DictionaryCorrection.swift`）
- Wispr Flow 功能页：https://wisprflow.ai/features
- Wispr Flow 词典与纠正规则官方文档：https://docs.wisprflow.ai/articles/4052411709-teach-flow-your-words-with-the-dictionary
- Apple Human Interface Guidelines（布局与设置规范）：https://developer.apple.com/design/human-interface-guidelines/layout 、https://developer.apple.com/design/human-interface-guidelines/settings

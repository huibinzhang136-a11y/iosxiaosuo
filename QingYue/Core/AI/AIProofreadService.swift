import Foundation

public enum AIProofreadError: LocalizedError, Sendable {
    case missingAPIKey
    case invalidEndpoint(String)
    case httpStatus(Int, String)
    case invalidResponse(String)
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "请先在下方填写 API Key（Gemini 可在 aistudio.google.com 免费获取）"
        case .invalidEndpoint(let raw):
            return "API 地址格式无效：\(raw)"
        case .httpStatus(let code, let detail):
            return detail.isEmpty ? "AI 接口返回错误（HTTP \(code)）" : "AI 接口错误（HTTP \(code)）：\(detail)"
        case .invalidResponse(let reason):
            return "AI 返回结果解析失败：\(reason)"
        case .networkFailure(let detail):
            return detail
        }
    }
}

public struct AIProofreadResult: Sendable {
    public let chapter: NovelChapter
    public let fixedCount: Int
    public let inspectedCount: Int
    public let detectedSwaps: [String: String]
    public let batchCount: Int

    public init(
        chapter: NovelChapter,
        fixedCount: Int,
        inspectedCount: Int,
        detectedSwaps: [String: String] = [:],
        batchCount: Int = 0
    ) {
        self.chapter = chapter
        self.fixedCount = fixedCount
        self.inspectedCount = inspectedCount
        self.detectedSwaps = detectedSwaps
        self.batchCount = batchCount
    }
}

public struct AIProofreadBatchItem: Equatable, Sendable {
    public let id: Int
    public let text: String
    public let isTarget: Bool

    public init(id: Int, text: String, isTarget: Bool) {
        self.id = id
        self.text = text
        self.isTarget = isTarget
    }
}

/// 通用 AI 乱码精校服务：原生支持 Google Gemini API 与 OpenAI 兼容协议（DeepSeek / 硅基流动 / 自定义反代）
/// 专门强化针对中文小说站「正常汉字互换型字体反爬」（如 人→渠、地→亢、命→欠、题→亏、承→并、静→净）的两步推理与全章覆盖
public final class AIProofreadService: @unchecked Sendable {
    public static let shared = AIProofreadService()

    private let session: URLSession
    private let proofreadStoreLock = NSLock()
    private static let proofreadURLsDefaultsKey = "qingyue.ai.proofread_urls.v1"
    private static let maxStoredProofreadURLs = 600

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 65
            config.timeoutIntervalForResource = 240
            self.session = URLSession(configuration: config)
        }
    }

    /// 跨重启记录已完成 AI 精校的章节 URL，防止对已缓存的干净章节重复消耗额度
    public func hasProofreadChapter(urlKey: String) -> Bool {
        proofreadStoreLock.lock()
        defer { proofreadStoreLock.unlock() }
        let list = UserDefaults.standard.stringArray(forKey: Self.proofreadURLsDefaultsKey) ?? []
        return list.contains(urlKey)
    }

    public func markChapterProofread(urlKey: String) {
        proofreadStoreLock.lock()
        defer { proofreadStoreLock.unlock() }
        var list = UserDefaults.standard.stringArray(forKey: Self.proofreadURLsDefaultsKey) ?? []
        list.removeAll { $0 == urlKey }
        list.append(urlKey)
        if list.count > Self.maxStoredProofreadURLs {
            list.removeFirst(list.count - Self.maxStoredProofreadURLs)
        }
        UserDefaults.standard.set(list, forKey: Self.proofreadURLsDefaultsKey)
    }

    public func unmarkChapterProofread(urlKey: String) {
        proofreadStoreLock.lock()
        defer { proofreadStoreLock.unlock() }
        var list = UserDefaults.standard.stringArray(forKey: Self.proofreadURLsDefaultsKey) ?? []
        list.removeAll { $0 == urlKey }
        UserDefaults.standard.set(list, forKey: Self.proofreadURLsDefaultsKey)
    }

    private static let fullChapterSystemPrompt = """
    你是极其严谨的中文网络小说校对与反爬乱字还原专家。
    许多中文小说网站存在「字体反爬换字混淆」：整章把若干常见汉字系统性地替换成了其他看似正常的汉字（例如把“人”换成“渠”、“地”换成“亢”、“命”换成“欠”、“题”换成“亏”、“承”换成“并”、“静”换成“净”，导致出现“全世界的渠、相家渠、面无表情亢道、平净问道、问亏、使欠、并诺”等不通顺错字），同时可能夹杂错别字、和谐星号（*）、拼音代字、残留 HTML 实体（如 &nbsp;）或句中网站水印。

    请严格按以下两步工作：
    第一步：先通读全部段落，找出本章反复出现的「反爬换字映射」（如 渠->人、欠->命、亏->题、亢->地、并->承、净->静），写入 JSON 的 "swaps" 对象（格式 {"错字":"正字"}；若本章没有系统换字则填 {}）。
    第二步：逐段仔细核对每一个标记了 [FIX id=数字] 的段落，结合词义与上下文语境修复所有反爬换字、错别字、星号/拼音代字、HTML 实体与句中水印：
    1. 必须结合词义判断，切忌机械全替！例如若“并”替代了“承”，则“并诺”改为“承诺”，但原本正确的“并没有/并且”必须保留原字；“平净问道”改为“平静问道”，但“干净”保留原字。
    2. 不要把明显是被换字的常用字误当成专有名词（如“全世界的渠、相家渠”显然是“人”被换成了“渠”，应改为“全世界的人、相家人”）。
    3. 绝对禁止润色正常文笔、扩写剧情、删减对话或改动真正的人物姓氏/地名/功法名。
    4. 只输出确实发生修改的 [FIX id=数字] 段落；完全无误的段落不要输出；[CTX] 段落仅作参考不要输出。

    严格输出纯 JSON 对象，不要附加任何解释或 Markdown 代码块，格式：
    {"swaps":{"错字":"正字"},"fixes":[{"id": 段落编号, "text": "修复后的完整段落文本"}]}
    如果没有任何需要修改的段落，返回 {"swaps":{},"fixes":[]}。
    """

    private static let targetedSystemPrompt = """
    你是严谨的中文网络小说文本校对助手。你的唯一任务是修复文本中的乱码、字体反爬错字、错别字、和谐星号（*）、拼音代字、残留 HTML 实体（如 &nbsp;）和夹杂在句子中间的网站水印。
    严格规则：
    1. 绝对禁止改写正常文笔、扩写剧情、删减正常对话或修改真正的人物地名。
    2. 若发现明显的字形替换错字（如 使欠->使命、问亏->问题、并诺->承诺、相家渠->相家人、平净->平静、亢道->地道），请一并结合语境修复并在 swaps 中记录。
    3. 只输出标记了 [FIX id=数字] 且确实需要修改的段落；完全正常的段落不要输出；[CTX] 段落仅作上下文参考不要输出。
    4. 严格输出纯 JSON 对象，不要附加任何解释或 Markdown 文本，格式：
    {"swaps":{},"fixes":[{"id": 段落编号, "text": "修复后的完整段落文本"}]}
    如果没有需要修改的段落，返回 {"swaps":{},"fixes":[]}。
    """

    /// 按字数与段落数智能分批，彻底移除旧版 24 段/4 批（最多 96 段）的截断上限
    public static func buildBatches(
        textBlocks: [(id: Int, text: String)],
        targetSet: Set<Int>,
        forceFullChapter: Bool
    ) -> [[AIProofreadBatchItem]] {
        let maxCharsPerBatch = forceFullChapter ? 2400 : 2200
        let maxItemsPerBatch = forceFullChapter ? 65 : 40
        let maxBatches = forceFullChapter ? 14 : 6

        var batches: [[AIProofreadBatchItem]] = []
        var currentBatch: [AIProofreadBatchItem] = []
        var currentChars = 0
        var includedIDsInBatch = Set<Int>()

        for (pos, entry) in textBlocks.enumerated() where targetSet.contains(entry.id) {
            var localSlice: [AIProofreadBatchItem] = []
            if !forceFullChapter, pos > 0 {
                let prev = textBlocks[pos - 1]
                if !includedIDsInBatch.contains(prev.id) {
                    localSlice.append(AIProofreadBatchItem(id: prev.id, text: prev.text, isTarget: targetSet.contains(prev.id)))
                }
            }
            if !includedIDsInBatch.contains(entry.id) {
                localSlice.append(AIProofreadBatchItem(id: entry.id, text: entry.text, isTarget: true))
            }
            if !forceFullChapter, pos + 1 < textBlocks.count {
                let next = textBlocks[pos + 1]
                if !includedIDsInBatch.contains(next.id) {
                    localSlice.append(AIProofreadBatchItem(id: next.id, text: next.text, isTarget: targetSet.contains(next.id)))
                }
            }

            let addedChars = localSlice.reduce(0) { $0 + $1.text.count }
            if !currentBatch.isEmpty && (currentChars + addedChars > maxCharsPerBatch || currentBatch.count + localSlice.count > maxItemsPerBatch) {
                batches.append(currentBatch)
                currentBatch = []
                currentChars = 0
                includedIDsInBatch.removeAll()
            }
            for item in localSlice {
                if !includedIDsInBatch.contains(item.id) {
                    currentBatch.append(item)
                    includedIDsInBatch.insert(item.id)
                    currentChars += item.text.count
                }
            }
        }
        if !currentBatch.isEmpty {
            batches.append(currentBatch)
        }
        return Array(batches.prefix(maxBatches))
    }

    /// 对当前章节执行 AI 精校：
    /// - `forceFullChapter == false`：仅校对本地检出的异常段落（带上下文）
    /// - `forceFullChapter == true`：全章无截断分批精校，并把前批识别出的字体反爬换字表传递给后续批次保持整章一致
    public func proofreadChapter(
        _ chapter: NovelChapter,
        settings: ReaderSettings,
        report: ChapterQualityReport,
        forceFullChapter: Bool,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> AIProofreadResult {
        let apiKey = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw AIProofreadError.missingAPIKey }

        let converter = ChineseConverter.shared
        var textBlocks: [(id: Int, text: String)] = []
        for (idx, block) in chapter.blocks.enumerated() {
            if case .text(let raw) = block {
                let converted = converter.convert(raw, mode: settings.convertMode, convertQuotes: settings.convertQuotes)
                if !converted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    textBlocks.append((id: idx, text: converted))
                }
            }
        }
        guard !textBlocks.isEmpty else {
            return AIProofreadResult(chapter: chapter, fixedCount: 0, inspectedCount: 0)
        }

        let useFullChapter = forceFullChapter || report.anomalousParagraphs.isEmpty
        let targetIDs: [Int] = useFullChapter
            ? textBlocks.map(\.id)
            : report.anomalousParagraphs.map(\.blockIndex)
        let targetSet = Set(targetIDs)

        let batches = Self.buildBatches(
            textBlocks: textBlocks,
            targetSet: targetSet,
            forceFullChapter: useFullChapter
        )
        var appliedFixes: [Int: String] = [:]
        var accumulatedSwaps: [String: String] = [:]
        let originalByID = Dictionary(uniqueKeysWithValues: textBlocks.map { ($0.id, $0.text) })
        let promptTemplate = useFullChapter ? Self.fullChapterSystemPrompt : Self.targetedSystemPrompt

        for (batchIdx, batch) in batches.enumerated() {
            onProgress?(batchIdx + 1, batches.count)

            var lines: [String] = []
            for item in batch {
                if item.isTarget {
                    lines.append("[FIX id=\(item.id)] \(item.text)")
                } else {
                    lines.append("[CTX] \(item.text)")
                }
            }

            var header = "请校对以下段落中标记为 [FIX id=数字] 的内容并按 JSON 返回 swaps 与需要修复的 fixes："
            if !accumulatedSwaps.isEmpty {
                let hints = accumulatedSwaps
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)→\($0.value)" }
                    .joined(separator: "、")
                header += "\n\n【前文已发现的疑似反爬换字规律（仅供参考，请务必结合词义语境核验，切勿误改原本正确的词）】：\(hints)"
            }
            let userPrompt = header + "\n\n" + lines.joined(separator: "\n")

            let rawOutput = try await callModel(
                systemPrompt: promptTemplate,
                userPrompt: userPrompt,
                settings: settings,
                expectJSON: true
            )
            let payload = Self.parseProofreadPayload(rawOutput)
            for (wrong, right) in payload.swaps {
                if accumulatedSwaps[wrong] == nil {
                    accumulatedSwaps[wrong] = right
                }
            }

            for fix in payload.fixes {
                guard targetSet.contains(fix.id),
                      let orig = originalByID[fix.id] else { continue }
                let cleaned = fix.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, cleaned != orig else { continue }
                // 防幻觉字数护栏：避免 AI 擅自大幅扩写或删光剧情
                let maxAllowed = max(orig.count * 2 + 24, 140)
                let minAllowed = orig.count > 20 ? max(4, orig.count / 3) : 1
                guard cleaned.count <= maxAllowed && cleaned.count >= minAllowed else { continue }
                appliedFixes[fix.id] = cleaned
            }
        }

        guard !appliedFixes.isEmpty else {
            return AIProofreadResult(
                chapter: chapter,
                fixedCount: 0,
                inspectedCount: targetIDs.count,
                detectedSwaps: accumulatedSwaps,
                batchCount: batches.count
            )
        }

        var updated = chapter
        var newBlocks = chapter.blocks
        for (idx, fixedText) in appliedFixes where idx >= 0 && idx < newBlocks.count {
            newBlocks[idx] = .text(fixedText)
        }
        updated.blocks = newBlocks
        return AIProofreadResult(
            chapter: updated,
            fixedCount: appliedFixes.count,
            inspectedCount: targetIDs.count,
            detectedSwaps: accumulatedSwaps,
            batchCount: batches.count
        )
    }

    /// 测试 API Key 与网络连通性
    public func testConnection(settings: ReaderSettings) async throws -> String {
        let apiKey = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw AIProofreadError.missingAPIKey }
        let reply = try await callModel(
            systemPrompt: "你是连通性测试助手，收到消息后只回复 OK 两个字母。",
            userPrompt: "ping",
            settings: settings,
            expectJSON: false
        )
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "连接成功" : "连接成功（模型响应：\(trimmed.prefix(16))）"
    }

    // MARK: - 双协议网络请求（Gemini 原生 + OpenAI 兼容）

    private func callModel(
        systemPrompt: String,
        userPrompt: String,
        settings: ReaderSettings,
        expectJSON: Bool
    ) async throws -> String {
        let apiKey = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBase = settings.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (rawBase.isEmpty ? settings.aiProvider.defaultBaseURL : rawBase)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rawModel = settings.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = rawModel.isEmpty ? settings.aiProvider.defaultModel : rawModel

        if settings.aiProvider.isGeminiNative {
            return try await callGeminiNative(
                baseURL: base,
                model: model,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                expectJSON: expectJSON
            )
        } else {
            return try await callOpenAICompatible(
                baseURL: base,
                model: model,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                expectJSON: expectJSON
            )
        }
    }

    private func callGeminiNative(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        expectJSON: Bool
    ) async throws -> String {
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        let endpointStr = "\(baseURL)/models/\(model):generateContent?key=\(encodedKey)"
        guard let url = URL(string: endpointStr) else {
            throw AIProofreadError.invalidEndpoint(endpointStr)
        }

        var generationConfig: [String: Any] = [
            "temperature": 0.1,
        ]
        if expectJSON {
            generationConfig["responseMimeType"] = "application/json"
            generationConfig["maxOutputTokens"] = 8192
        }

        let payload: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]],
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": userPrompt]],
                ],
            ],
            "generationConfig": generationConfig,
        ]

        var request = URLRequest(url: url, timeoutInterval: 65)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIProofreadError.networkFailure("无法连接 Gemini 接口（请检查代理/网络）：\(error.localizedDescription)")
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let detail = extractErrorMessage(from: data)
            throw AIProofreadError.httpStatus(http.statusCode, detail)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw AIProofreadError.invalidResponse("未找到 candidates 文本字段")
        }

        let joined = parts.compactMap { $0["text"] as? String }.joined()
        guard !joined.isEmpty else {
            throw AIProofreadError.invalidResponse("模型返回空文本")
        }
        return joined
    }

    private func callOpenAICompatible(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        expectJSON: Bool
    ) async throws -> String {
        let endpointStr = baseURL.hasSuffix("/chat/completions") ? baseURL : "\(baseURL)/chat/completions"
        guard let url = URL(string: endpointStr) else {
            throw AIProofreadError.invalidEndpoint(endpointStr)
        }

        var payload: [String: Any] = [
            "model": model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]
        if expectJSON {
            payload["response_format"] = ["type": "json_object"]
        }

        var request = URLRequest(url: url, timeoutInterval: 65)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIProofreadError.networkFailure("网络请求失败：\(error.localizedDescription)")
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let detail = extractErrorMessage(from: data)
            throw AIProofreadError.httpStatus(http.statusCode, detail)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIProofreadError.invalidResponse("未找到 choices.message.content 字段")
        }
        return content
    }

    private func extractErrorMessage(from data: Data) -> String {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = root["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return String(msg.prefix(120))
        }
        return String(decoding: data.prefix(120), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 强健 JSON 解析（兼容 Markdown 代码块包裹 + swaps 换字表提取）

    public static func parseFixesJSON(_ rawText: String) -> [(id: Int, text: String)] {
        parseProofreadPayload(rawText).fixes
    }

    public static func parseProofreadPayload(_ rawText: String) -> (swaps: [String: String], fixes: [(id: Int, text: String)]) {
        var cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                cleaned = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true ? 1 : 0).joined(separator: "\n")
            }
        }

        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let data = cleaned.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([:], [])
        }

        var swaps: [String: String] = [:]
        if let rawSwaps = root["swaps"] as? [String: Any] {
            for (k, v) in rawSwaps {
                guard let val = v as? String else { continue }
                let tk = k.trimmingCharacters(in: .whitespacesAndNewlines)
                let tv = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if tk.count == 1, tv.count == 1, tk != tv {
                    swaps[tk] = tv
                }
            }
        }

        var results: [(id: Int, text: String)] = []
        if let fixes = root["fixes"] as? [[String: Any]] {
            for entry in fixes {
                let idVal: Int?
                if let intID = entry["id"] as? Int {
                    idVal = intID
                } else if let strID = entry["id"] as? String, let parsed = Int(strID) {
                    idVal = parsed
                } else {
                    idVal = nil
                }
                guard let id = idVal, let text = entry["text"] as? String else { continue }
                results.append((id: id, text: text))
            }
        }
        return (swaps, results)
    }
}

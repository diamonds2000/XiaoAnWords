import Foundation
import SwiftData

/// 云端判定结果缓存：同一个（单词 + 答案）只请求一次
@Model
final class VerdictRecord {
    /// wordId + 分隔符 + 归一化答案
    @Attribute(.unique) var key: String
    var wordId: String
    var answer: String
    var correct: Bool
    var createdAt: Date

    init(wordId: String, answer: String, correct: Bool, createdAt: Date = Date()) {
        self.key = VerdictRecord.makeKey(wordId: wordId, answer: answer)
        self.wordId = wordId
        self.answer = answer
        self.correct = correct
        self.createdAt = createdAt
    }

    static func makeKey(wordId: String, answer: String) -> String {
        "\(wordId)\u{1F}\(answer)"
    }
}

/// SwiftData 实现的判定缓存
@MainActor
final class SwiftDataVerdictCache: VerdictCaching {

    private let context: ModelContext
    /// 缓存有效期（天）；0 表示永不过期
    private let ttlDays: Int

    init(context: ModelContext, ttlDays: Int = 30) {
        self.context = context
        self.ttlDays = ttlDays
    }

    func lookup(wordId: String, key: String) -> Bool? {
        let composite = VerdictRecord.makeKey(wordId: wordId, answer: key)
        var descriptor = FetchDescriptor<VerdictRecord>(
            predicate: #Predicate { $0.key == composite }
        )
        descriptor.fetchLimit = 1

        guard let record = try? context.fetch(descriptor).first else { return nil }

        if ttlDays > 0,
           let expiry = Calendar.current.date(byAdding: .day, value: ttlDays, to: record.createdAt),
           expiry < Date() {
            context.delete(record)
            try? context.save()
            return nil
        }
        return record.correct
    }

    func store(wordId: String, key: String, correct: Bool) {
        let composite = VerdictRecord.makeKey(wordId: wordId, answer: key)
        // 已存在则更新（理论上唯一约束已拦截，这里兜一层）
        var descriptor = FetchDescriptor<VerdictRecord>(
            predicate: #Predicate { $0.key == composite }
        )
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
            existing.correct = correct
            existing.createdAt = Date()
        } else {
            context.insert(VerdictRecord(wordId: wordId, answer: key, correct: correct))
        }
        try? context.save()
    }

    /// 清空全部缓存（设置页用）
    func clearAll() {
        guard let records = try? context.fetch(FetchDescriptor<VerdictRecord>()) else { return }
        for record in records { context.delete(record) }
        try? context.save()
    }

    /// 清理过期缓存
    func purgeExpired() {
        guard ttlDays > 0,
              let cutoff = Calendar.current.date(byAdding: .day, value: -ttlDays, to: Date())
        else { return }
        let descriptor = FetchDescriptor<VerdictRecord>(
            predicate: #Predicate { $0.createdAt < cutoff }
        )
        guard let records = try? context.fetch(descriptor) else { return }
        for record in records { context.delete(record) }
        try? context.save()
    }

    func count() -> Int {
        (try? context.fetchCount(FetchDescriptor<VerdictRecord>())) ?? 0
    }
}

/// 纯内存缓存（测试与预览用）
final class InMemoryVerdictCache: VerdictCaching {
    private(set) var storage: [String: Bool] = [:]

    func lookup(wordId: String, key: String) -> Bool? {
        storage[VerdictRecord.makeKey(wordId: wordId, answer: key)]
    }

    func store(wordId: String, key: String, correct: Bool) {
        storage[VerdictRecord.makeKey(wordId: wordId, answer: key)] = correct
    }
}

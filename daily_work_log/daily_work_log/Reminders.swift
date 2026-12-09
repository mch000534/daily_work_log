//
//  Reminders.swift
//  daily_work_log
//
//  每日提醒。iOS 的本地通知無法在發送當下檢查「今天有沒有寫紀錄」，因此改為：
//  依設定排定未來 14 天的提醒，今天已有記錄就跳過今天；每次記錄或設定變更、App 回到前景時重新排定。
//

import Foundation
import UserNotifications

nonisolated enum ReminderScheduler {
    private static let identifierPrefix = "daily-work-log-reminder-"
    private static let planningDays = 14
    private static var lastPlanKey = ""
    private static let title = "每日工作紀錄提醒"
    private static let body = "今天還沒有寫紀錄，花 1 分鐘記下重點吧。"

    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        default:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
    }

    static func refresh(settings: AppSettings, todayHasEntry: Bool, force: Bool = false) {
        guard settings.reminderEnabled, AppSettings.isValidTime(settings.reminderTime) else {
            if lastPlanKey.isEmpty && !force { return }        // 先前沒有排程，不需清除
            lastPlanKey = ""
            let center = UNUserNotificationCenter.current()
            Task {
                let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
                if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
            }
            return
        }

        let today = Day.today()
        let planKey = "\(today)|\(settings.reminderTime)|\(settings.reminderWeekdaysOnly)|\(todayHasEntry)"
        guard force || planKey != lastPlanKey else { return }
        lastPlanKey = planKey

        let time = settings.reminderHourAndMinute
        let weekdaysOnly = settings.reminderWeekdaysOnly
        let calendar = Calendar.current
        let now = Date()
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        Task {
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
            if !old.isEmpty { center.removePendingNotificationRequests(withIdentifiers: old) }

            for offset in 0..<planningDays {
                let date = Day.shift(today, by: offset)
                guard let midnight = Day.date(from: date),
                      let fireDate = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: midnight) else { continue }
                if weekdaysOnly && !Day.isWeekday(date) { continue }
                if offset == 0 && (todayHasEntry || fireDate <= now) { continue }
                var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                components.second = 0
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                do {
                    try await center.add(UNNotificationRequest(identifier: identifierPrefix + date, content: content, trigger: trigger))
                } catch {
                    lastPlanKey = ""            // 排程失敗時允許下次重試
                }
            }
        }
    }
}

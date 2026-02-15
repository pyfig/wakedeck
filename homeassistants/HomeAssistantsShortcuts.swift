import AppIntents
import Foundation

private enum ShortcutsComputerStore {
    static let key = "computers"

    static func load() -> [Computer] {
        guard let data = UserDefaults.standard.data(forKey: key) else {
            return []
        }

        return (try? JSONDecoder().decode([Computer].self, from: data)) ?? []
    }
}

struct WakeAllComputersIntent: AppIntent {
    static var title: LocalizedStringResource = "Включить все компьютеры"
    static var description = IntentDescription("Отправляет Wake-on-LAN для всех сохраненных компьютеров.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let computers = ShortcutsComputerStore.load()
        guard !computers.isEmpty else {
            return .result(dialog: "Список компьютеров пуст.")
        }

        let wolService = WakeOnLanService()
        var successCount = 0
        var failCount = 0

        for computer in computers {
            await wolService.sendPacket(to: computer)
            if wolService.isSuccess {
                successCount += 1
            } else {
                failCount += 1
            }
        }

        return .result(dialog: "Включение: успешно \(successCount), ошибок \(failCount).")
    }
}

struct ShutdownAllComputersIntent: AppIntent {
    static var title: LocalizedStringResource = "Выключить все компьютеры"
    static var description = IntentDescription("Выключает по SSH все компьютеры, где SSH включен.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let computers = ShortcutsComputerStore.load().filter { $0.sshEnabled }
        guard !computers.isEmpty else {
            return .result(dialog: "Нет компьютеров с включенным SSH.")
        }

        let shutdownService = ShutdownService()
        var successCount = 0
        var failCount = 0

        for computer in computers {
            await shutdownService.shutdown(computer: computer)
            if shutdownService.isSuccess {
                successCount += 1
            } else {
                failCount += 1
            }
        }

        return .result(dialog: "Выключение: успешно \(successCount), ошибок \(failCount).")
    }
}

struct RebootAllComputersIntent: AppIntent {
    static var title: LocalizedStringResource = "Перезагрузить все компьютеры"
    static var description = IntentDescription("Перезагружает по SSH все компьютеры, где SSH включен.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let computers = ShortcutsComputerStore.load().filter { $0.sshEnabled }
        guard !computers.isEmpty else {
            return .result(dialog: "Нет компьютеров с включенным SSH.")
        }

        let shutdownService = ShutdownService()
        var successCount = 0
        var failCount = 0

        for computer in computers {
            await shutdownService.reboot(computer: computer)
            if shutdownService.isSuccess {
                successCount += 1
            } else {
                failCount += 1
            }
        }

        return .result(dialog: "Перезагрузка: успешно \(successCount), ошибок \(failCount).")
    }
}

struct HomeAssistantsAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WakeAllComputersIntent(),
            phrases: [
                "Включить все компьютеры в \(.applicationName)",
                "Разбудить все компьютеры в \(.applicationName)"
            ],
            shortTitle: "Включить все",
            systemImageName: "power"
        )
        AppShortcut(
            intent: ShutdownAllComputersIntent(),
            phrases: [
                "Выключить все компьютеры в \(.applicationName)",
                "Отключить все компьютеры в \(.applicationName)"
            ],
            shortTitle: "Выключить все",
            systemImageName: "poweroff"
        )
        AppShortcut(
            intent: RebootAllComputersIntent(),
            phrases: [
                "Перезагрузить все компьютеры в \(.applicationName)",
                "Рестарт всех компьютеров в \(.applicationName)"
            ],
            shortTitle: "Перезагрузить все",
            systemImageName: "arrow.clockwise"
        )
    }
}

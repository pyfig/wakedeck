import SwiftUI
import Foundation
import Network
import Combine

enum HostStatus: Equatable {
    case unknown
    case checking
    case online
    case offline

    var title: String {
        switch self {
        case .unknown: return "Неизвестно"
        case .checking: return "Проверка..."
        case .online: return "В сети"
        case .offline: return "Не в сети"
        }
    }

    var color: Color {
        switch self {
        case .unknown: return .gray
        case .checking: return .orange
        case .online: return .green
        case .offline: return .red
        }
    }

    var iconName: String {
        switch self {
        case .online: return "checkmark"
        case .offline: return "xmark"
        case .checking: return "ellipsis"
        case .unknown: return "questionmark"
        }
    }
}

@MainActor
final class HostStatusService: ObservableObject {
    @Published private(set) var statuses: [UUID: HostStatus] = [:]

    func status(for computer: Computer) -> HostStatus {
        statuses[computer.id] ?? .unknown
    }

    func refreshStatuses(for computers: [Computer]) async {
        for computer in computers {
            statuses[computer.id] = .checking
        }

        await withTaskGroup(of: (UUID, HostStatus).self) { group in
            for computer in computers {
                group.addTask {
                    let status = await Self.checkStatus(for: computer)
                    return (computer.id, status)
                }
            }

            for await (computerID, status) in group {
                statuses[computerID] = status
            }
        }
    }

    private static func checkStatus(for computer: Computer) async -> HostStatus {
        let host = computer.ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard IPAddressValidator.isValidIPAddress(host) else {
            return .unknown
        }

        let ports: [UInt16] = computer.sshEnabled ? [22, 3389, 445, 135] : [3389, 445, 135, 22]

        for port in ports {
            let reachable = await probeTCP(host: host, port: port, timeout: 1.2)
            if reachable {
                return .online
            }
        }

        return .offline
    }

    private static func probeTCP(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return false
        }

        return await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let queue = DispatchQueue(label: "HostProbe.\(host).\(port)")
            var didFinish = false

            @Sendable func finish(_ value: Bool) {
                if didFinish { return }
                didFinish = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }

            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(false)
            }
        }
    }
}

struct ContentView: View {
    @Environment(\.openURL) private var openURL
    @StateObject private var wolService = WakeOnLanService()
    @StateObject private var shutdownService = ShutdownService()
    @StateObject private var hostStatusService = HostStatusService()
    @State private var showingAddComputer = false
    @State private var computerToEdit: Computer?
    @State private var editingIndex: Int = -1
    @State private var isOperationInProgress = false
    @State private var alertMessage: String?
    @State private var showAlert = false
    
    @AppStorage("computers") private var computersData: Data = Data()
    private let statusRefreshTimer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()
    
    @State private var computers: [Computer] = []
    
    var body: some View {
        ZStack {
            Color.clear
            .ignoresSafeArea()

            TabView {
                computersTab
                    .tabItem {
                        Label("Машины", systemImage: "desktopcomputer")
                    }

                bulkControlTab
                    .tabItem {
                        Label("Все сразу", systemImage: "power.circle")
                    }
            }

            if isOperationInProgress {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()

                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.5)
                        .tint(.white)
                    Text("Пожалуйста, подождите...")
                        .font(.headline)
                        .foregroundColor(.white)
                }
                .padding(32)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .sheet(isPresented: $showingAddComputer) {
            AddComputerView(computers: $computers)
        }
        .sheet(item: $computerToEdit) { computer in
            EditComputerView(computer: computer, computers: $computers, editIndex: editingIndex)
        }
        .onAppear {
            loadComputers()
            Task { await refreshHostStatuses() }
        }
        .onChange(of: computers) { _, _ in
            Task { await refreshHostStatuses() }
        }
        .onReceive(statusRefreshTimer) { _ in
            Task { await refreshHostStatuses() }
        }
        .alert("Результат операции", isPresented: $showAlert) {
            Button("ОК") {
                showAlert = false
            }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var computersTab: some View {
        NavigationStack {
            Group {
                if computers.isEmpty {
                    EmptyStateView(onAdd: { showingAddComputer = true })
                } else {
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            ForEach(computers) { computer in
                                ComputerCard(
                                    computer: computer,
                                    wolService: wolService,
                                    shutdownService: shutdownService,
                                    hostStatus: hostStatusService.status(for: computer),
                                    isOperationInProgress: isOperationInProgress,
                                    alertMessage: $alertMessage,
                                    showAlert: $showAlert,
                                    onWake: {
                                        Task {
                                            await wolService.sendPacket(to: computer)
                                            if wolService.isSuccess {
                                                self.alertMessage = "✅ Магический пакет отправлен на \(computer.name)"
                                                self.showAlert = true
                                            } else if let error = wolService.lastError {
                                                self.alertMessage = "❌ Не удалось включить \(computer.name): \(error.localizedDescription)"
                                                self.showAlert = true
                                            }
                                        }
                                    },
                                    onEdit: {
                                        if let idx = computers.firstIndex(where: { $0.id == computer.id }) {
                                            editingIndex = idx
                                            computerToEdit = computer
                                        }
                                    },
                                    onDelete: {
                                        deleteComputer(computer)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("поставьте чай")
            .toolbar {
                #if os(macOS)
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await refreshHostStatuses() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                #else
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await refreshHostStatuses() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddComputer = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .liquidGlassProminentCompat()
                    .tint(.blue)
                }
            }
        }
    }

    private var bulkControlTab: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Управление всеми машинами")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    Task {
                        await wakeAllComputers()
                    }
                } label: {
                    Label("Включить все машины", systemImage: "power")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .liquidGlassProminentCompat()
                .disabled(isOperationInProgress || computers.isEmpty)

                Button {
                    Task {
                        await shutdownAllComputers()
                    }
                } label: {
                    Label("Выключить все машины", systemImage: "xmark.circle")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .liquidGlassProminentCompat()
                .disabled(isOperationInProgress || computers.filter({ $0.sshEnabled }).isEmpty)

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Всего машин: \(computers.count)")
                        Text("Онлайн: \(computers.filter { hostStatusService.status(for: $0) == .online }.count)")
                        Text("Можно выключить по SSH: \(computers.filter({ $0.sshEnabled }).count)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(.clear)

                if #available(iOS 17.0, macOS 14.0, *) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Команды Siri и Shortcuts")
                                .font(.headline)
                            Text("Нажмите на нужную команду, чтобы добавить ее в Shortcuts.")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Button {
                                openShortcutsApp()
                            } label: {
                                Label("Включить все компьютеры", systemImage: "power")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                openShortcutsApp()
                            } label: {
                                Label("Выключить все компьютеры", systemImage: "poweroff")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                openShortcutsApp()
                            } label: {
                                Label("Перезагрузить все компьютеры", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(.clear)
                }

                Spacer()
            }
            .padding()
            .navigationTitle("Все сразу")
        }
    }
    
    private func loadComputers() {
        guard let decoded = try? JSONDecoder().decode([Computer].self, from: computersData) else { return }
        computers = decoded
    }
    
    private func saveComputers() {
        guard let encoded = try? JSONEncoder().encode(computers) else { return }
        computersData = encoded
    }

    private func refreshHostStatuses() async {
        await hostStatusService.refreshStatuses(for: computers)
    }

    private func openShortcutsApp() {
        guard let url = URL(string: "shortcuts://") else { return }
        openURL(url)
    }
    
    private func deleteComputers(at offsets: IndexSet) {
        computers.remove(atOffsets: offsets)
        saveComputers()
    }

    private func deleteComputer(_ computer: Computer) {
        guard let idx = computers.firstIndex(where: { $0.id == computer.id }) else { return }
        computers.remove(at: idx)
        saveComputers()
    }
    
    private func validateComputer(_ computer: Computer, operation: String) -> Bool {
        switch operation {
        case "wake":
            if computer.macAddress.isEmpty {
                alertMessage = "❌ Для Wake-on-LAN нужен MAC-адрес"
                showAlert = true
                return false
            }
        case "shutdown", "reboot":
            if !computer.sshEnabled {
                alertMessage = "❌ Для \(computer.name) не включен SSH"
                showAlert = true
                return false
            }
            if computer.ipAddress.isEmpty {
                alertMessage = "❌ Для SSH нужен IP-адрес"
                showAlert = true
                return false
            }
            if computer.sshUsername.isEmpty {
                alertMessage = "❌ Для SSH нужно имя пользователя"
                showAlert = true
                return false
            }
        default:
            break
        }
        return true
    }
    
    private func wakeAllComputers() async {
        isOperationInProgress = true
        defer { isOperationInProgress = false }
        
        var successCount = 0
        var failCount = 0
        
        for computer in computers where !computer.macAddress.isEmpty {
            await wolService.sendPacket(to: computer)
            if wolService.isSuccess {
                successCount += 1
            } else {
                failCount += 1
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        
        alertMessage = "⚡️ Отправлено пакетов: \(successCount), ошибок: \(failCount)"
        showAlert = true
    }
    
    private func shutdownAllComputers() async {
        isOperationInProgress = true
        defer { isOperationInProgress = false }
        
        var successCount = 0
        var failCount = 0
        
        for computer in computers where computer.sshEnabled {
            guard validateComputer(computer, operation: "shutdown") else {
                failCount += 1
                continue
            }
            await shutdownService.shutdown(computer: computer)
            if shutdownService.isSuccess {
                successCount += 1
            } else {
                failCount += 1
            }
        }
        
        alertMessage = "🔌 Выключение: успешно \(successCount), ошибок \(failCount)"
        showAlert = true
    }
}

struct EmptyStateView: View {
    let onAdd: () -> Void
    
    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 80))
                .foregroundStyle(.linearGradient(
                    colors: [.white.opacity(0.9), .gray.opacity(0.7)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            
            VStack(spacing: 8) {
                Text("Кажется, но все чисто")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                
                Text("Нажми на плюсик и добавь компьютер в список")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            
            Button {
                onAdd()
            } label: {
                Label("Добавить компьютер", systemImage: "plus")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            }
            .liquidGlassProminentCompat()
            .tint(.gray)
        }
        .padding(40)
    }
}

struct ComputerCard: View {
    let computer: Computer
    @ObservedObject var wolService: WakeOnLanService
    @ObservedObject var shutdownService: ShutdownService
    let hostStatus: HostStatus
    let isOperationInProgress: Bool
    @Binding var alertMessage: String?
    @Binding var showAlert: Bool
    let onWake: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var showingMessagePrompt = false
    @State private var messageText = ""
    
    private func validateComputer(_ operation: String) -> Bool {
        switch operation {
        case "wake":
            if computer.macAddress.isEmpty {
                alertMessage = "❌ Для Wake-on-LAN нужен MAC-адрес"
                showAlert = true
                return false
            }
        case "shutdown", "reboot", "message":
            if !computer.sshEnabled {
                alertMessage = "❌ Для \(computer.name) не включен SSH"
                showAlert = true
                return false
            }
            if computer.ipAddress.isEmpty {
                alertMessage = "❌ Для SSH нужен IP-адрес"
                showAlert = true
                return false
            }
            if computer.sshUsername.isEmpty {
                alertMessage = "❌ Для SSH нужно имя пользователя"
                showAlert = true
                return false
            }
        default:
            break
        }
        return true
    }

    private func sendMessage() async {
        guard validateComputer("message") else { return }

        let trimmed = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            alertMessage = "❌ Сообщение пустое"
            showAlert = true
            return
        }

        await shutdownService.sendMessage(computer: computer, message: trimmed)
        if shutdownService.isSuccess {
            alertMessage = "✅ Сообщение отправлено: \(computer.name)"
            showAlert = true
            messageText = ""
        } else if let error = shutdownService.lastError {
            alertMessage = "❌ Ошибка SSH: \(error.localizedDescription)"
            showAlert = true
        }
    }
    
    private func shutdownComputer() async {
        guard validateComputer("shutdown") else { return }
        
        await shutdownService.shutdown(computer: computer)
        if shutdownService.isSuccess {
            alertMessage = "✅ \(computer.name) выключается"
            showAlert = true
        } else if let error = shutdownService.lastError {
            alertMessage = "❌ Ошибка SSH: \(error.localizedDescription)"
            showAlert = true
        }
    }
    
    private func rebootComputer() async {
        guard validateComputer("reboot") else { return }
        
        await shutdownService.reboot(computer: computer)
        if shutdownService.isSuccess {
            alertMessage = "✅ \(computer.name) перезагружается"
            showAlert = true
        } else if let error = shutdownService.lastError {
            alertMessage = "❌ Ошибка SSH: \(error.localizedDescription)"
            showAlert = true
        }
    }
    
    var body: some View {
        let accent = computer.sshEnabled ? Color.blue : Color.teal
        let accentSoft = accent.opacity(0.18)

        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(
                        colors: [accent.opacity(0.35), accent.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 56, height: 56)

                Image(systemName: computer.iconName)
                    .font(.title2)
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(computer.name)
                        .font(.headline)
                        .foregroundStyle(.primary)

                    HStack(spacing: 6) {
                        Image(systemName: hostStatus.iconName)
                            .font(.caption2.weight(.bold))
                        Text(hostStatus.title)
                            .font(.caption)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(hostStatus.color.opacity(0.18))
                    .foregroundStyle(hostStatus.color)
                    .clipShape(Capsule())
                }

                HStack(spacing: 8) {
                    if !computer.macAddress.isEmpty {
                        Label(computer.macAddress, systemImage: "wifi")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(Capsule())
                    }

                    if computer.sshEnabled && !computer.ipAddress.isEmpty {
                        Label(computer.ipAddress, systemImage: "network")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(Capsule())
                    }
                }
                .font(.system(.caption, design: .monospaced))
            }

            Spacer()

            Menu {
                Button {
                    onWake()
                } label: {
                    Label("Включить", systemImage: "power")
                }
                .disabled(isOperationInProgress || wolService.isSending)

                if computer.sshEnabled {
                    Button {
                        Task {
                            await shutdownComputer()
                        }
                    } label: {
                        Label("Выключить", systemImage: "bolt.fill")
                    }
                    .disabled(isOperationInProgress || shutdownService.isShuttingDown)

                    Button {
                        Task {
                            await rebootComputer()
                        }
                    } label: {
                        Label("Перезагрузить", systemImage: "arrow.clockwise")
                    }
                    .disabled(isOperationInProgress || shutdownService.isShuttingDown)

                    Button {
                        showingMessagePrompt = true
                    } label: {
                        Label("Сообщение", systemImage: "message")
                    }
                    .disabled(isOperationInProgress || shutdownService.isShuttingDown)
                }

                Divider()

                Button {
                    onEdit()
                } label: {
                    Label("Редактировать", systemImage: "pencil")
                }

                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Удалить", systemImage: "trash")
                }
            } label: {
                if isOperationInProgress || wolService.isSending || shutdownService.isShuttingDown {
                    ProgressView()
                } else {
                    ZStack {
                        Circle()
                            .fill(accent)
                            .frame(width: 44, height: 44)

                        Image(systemName: "power")
                            .font(.title3)
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(
                            colors: [accentSoft, .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(LinearGradient(
                            colors: [accent.opacity(0.35), .white.opacity(0.2)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 6)
        .sensoryFeedback(.success, trigger: wolService.isSuccess)
        .contentShape(Rectangle())
        .onTapGesture {
            onEdit()
        }
        .alert("Отправить сообщение", isPresented: $showingMessagePrompt) {
            TextField("Текст сообщения", text: $messageText)
            Button("Отправить") {
                Task {
                    await sendMessage()
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Сообщение будет отправлено через SSH на Windows")
        }
    }
}

private extension View {
    @ViewBuilder
    func liquidGlassProminentCompat() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}

struct AddComputerView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var computers: [Computer]
    
    @State private var name = ""
    @State private var macAddress = ""
    @State private var ipAddress = ""
    @State private var broadcastAddress = "255.255.255.255"
    @State private var port: String = "9"
    @State private var selectedIcon = "desktopcomputer"
    @State private var sshEnabled = false
    @State private var sshAuthType: SSHAuthType = .password
    @State private var sshUsername = ""
    @State private var sshPassword = ""
    @State private var sshKeyPath = ""
    
    @State private var showingError = false
    @State private var errorMessage = ""
    @State private var isTestingConnection = false
    
    var body: some View {
        NavigationStack {
            Form {
                Section("Ранее добавленные") {
                    if computers.isEmpty {
                        Text("Список пуст")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(computers) { computer in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(computer.name)
                                    .font(.headline)
                                HStack(spacing: 8) {
                                    Text(computer.macAddress)
                                    if !computer.ipAddress.isEmpty {
                                        Text("•")
                                        Text(computer.ipAddress)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                Section("Информация о компьютере") {
                    TextField("Имя", text: $name)
                        .textContentType(.name)
                    
                    Picker("Иконка", selection: $selectedIcon) {
                        ForEach(Computer.availableIcons, id: \.self) { icon in
                            Image(systemName: icon).tag(icon)
                        }
                    }
                }
                
                Section("Сеть") {
                    TextField("MAC-адрес", text: $macAddress)
                    TextField("IP-адрес (опционально)", text: $ipAddress)
                    TextField("Широковещательный адрес", text: $broadcastAddress)
                    TextField("Порт", text: $port)
                }
                
                Section("SSH (для выключения/перезагрузки)") {
                    Toggle("Включить SSH", isOn: $sshEnabled)
                    if sshEnabled {
                        Picker("Тип авторизации", selection: $sshAuthType) {
                            ForEach(SSHAuthType.allCases, id: \.self) { type in
                                Text(type.displayName).tag(type)
                            }
                        }
                        TextField("Имя пользователя", text: $sshUsername)
                        if sshAuthType == .password {
                            SecureField("Пароль", text: $sshPassword)
                        } else {
                            TextField("Путь к ключу (~/.ssh/id_rsa)", text: $sshKeyPath)
                        }
                        
                        Button {
                            Task {
                                await testSSHConnection()
                            }
                        } label: {
                            HStack {
                                if isTestingConnection {
                                    ProgressView()
                                        .scaleEffect(0.7)
                                }
                                Text("Проверить подключение")
                            }
                        }
                        .disabled(isTestingConnection || ipAddress.isEmpty || sshUsername.isEmpty)
                    }
                }
                
                Section {
                    Text("MAC формат: XX:XX:XX:XX:XX:XX или XXXXXXXXXXXX")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Добавить компьютер")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
                        saveComputer()
                    }
                    .disabled(name.isEmpty || macAddress.isEmpty)
                }
            }
            .alert("Ошибка", isPresented: $showingError) {
                Button("ОК", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
        }
    }
    
    private func saveComputer() {
        let formattedMAC = MACAddressValidator.format(macAddress)
        
        guard MACAddressValidator.isValid(formattedMAC) else {
            errorMessage = "Неверный формат MAC-адреса"
            showingError = true
            return
        }
        
        guard let portNumber = UInt16(port) else {
            errorMessage = "Неверный номер порта"
            showingError = true
            return
        }
        
        let computer = Computer(
            name: name,
            macAddress: formattedMAC,
            ipAddress: ipAddress,
            broadcastAddress: broadcastAddress.isEmpty ? "255.255.255.255" : broadcastAddress,
            port: portNumber,
            iconName: selectedIcon,
            sshEnabled: sshEnabled,
            sshAuthType: sshAuthType,
            sshUsername: sshUsername,
            sshPassword: sshPassword,
            sshKeyPath: sshKeyPath
        )
        
        computers.append(computer)
        saveToStorage()
        dismiss()
    }
    
    private func saveToStorage() {
        guard let encoded = try? JSONEncoder().encode(computers) else { return }
        UserDefaults.standard.set(encoded, forKey: "computers")
    }
    
    private func testSSHConnection() async {
        guard !ipAddress.isEmpty, !sshUsername.isEmpty else {
            errorMessage = "Нужны IP-адрес и имя пользователя"
            showingError = true
            return
        }
        
        isTestingConnection = true
        
        let sshManager = SSHManager()
        
        do {
            if sshAuthType == .password {
                _ = try await sshManager.connect(
                    host: ipAddress,
                    username: sshUsername,
                    password: sshPassword
                )
            } else {
                _ = try await sshManager.connect(
                    host: ipAddress,
                    username: sshUsername,
                    keyPath: sshKeyPath
                )
            }
            
            errorMessage = "✅ SSH-подключение успешно"
            showingError = true
            sshManager.disconnect()
        } catch {
            errorMessage = "❌ Ошибка подключения: \(error.localizedDescription)"
            showingError = true
        }
        
        isTestingConnection = false
    }
}

struct EditComputerView: View {
    @Environment(\.dismiss) private var dismiss
    let computer: Computer
    @Binding var computers: [Computer]
    let editIndex: Int
    
    @State private var name: String
    @State private var macAddress: String
    @State private var ipAddress: String
    @State private var broadcastAddress: String
    @State private var port: String
    @State private var selectedIcon: String
    @State private var sshEnabled: Bool
    @State private var sshAuthType: SSHAuthType
    @State private var sshUsername: String
    @State private var sshPassword: String
    @State private var sshKeyPath: String
    
    @State private var showingError = false
    @State private var errorMessage = ""
    @State private var isTestingConnection = false
    
    init(computer: Computer, computers: Binding<[Computer]>, editIndex: Int) {
        self.computer = computer
        self._computers = computers
        self.editIndex = editIndex
        self._name = State(initialValue: computer.name)
        self._macAddress = State(initialValue: computer.macAddress)
        self._ipAddress = State(initialValue: computer.ipAddress)
        self._broadcastAddress = State(initialValue: computer.broadcastAddress)
        self._port = State(initialValue: String(computer.port))
        self._selectedIcon = State(initialValue: computer.iconName)
        self._sshEnabled = State(initialValue: computer.sshEnabled)
        self._sshAuthType = State(initialValue: computer.sshAuthType)
        self._sshUsername = State(initialValue: computer.sshUsername)
        self._sshPassword = State(initialValue: computer.sshPassword)
        self._sshKeyPath = State(initialValue: computer.sshKeyPath)
    }
    
    var body: some View {
        NavigationStack {
            Form {
                Section("Информация о компьютере") {
                    TextField("Имя", text: $name)
                        .textContentType(.name)
                    
                    Picker("Иконка", selection: $selectedIcon) {
                        ForEach(Computer.availableIcons, id: \.self) { icon in
                            Image(systemName: icon).tag(icon)
                        }
                    }
                }
                
                Section("Сеть") {
                    TextField("MAC-адрес", text: $macAddress)
                    TextField("IP-адрес (опционально)", text: $ipAddress)
                    TextField("Широковещательный адрес", text: $broadcastAddress)
                    TextField("Порт", text: $port)
                }
                
                Section("SSH (для выключения/перезагрузки)") {
                    Toggle("Включить SSH", isOn: $sshEnabled)
                    if sshEnabled {
                        Picker("Тип авторизации", selection: $sshAuthType) {
                            ForEach(SSHAuthType.allCases, id: \.self) { type in
                                Text(type.displayName).tag(type)
                            }
                        }
                        TextField("Имя пользователя", text: $sshUsername)
                        if sshAuthType == .password {
                            SecureField("Пароль", text: $sshPassword)
                        } else {
                            TextField("Путь к ключу (~/.ssh/id_rsa)", text: $sshKeyPath)
                        }
                        
                        Button {
                            Task {
                                await testSSHConnection()
                            }
                        } label: {
                            HStack {
                                if isTestingConnection {
                                    ProgressView()
                                        .scaleEffect(0.7)
                                }
                                Text("Проверить подключение")
                            }
                        }
                        .disabled(isTestingConnection || ipAddress.isEmpty || sshUsername.isEmpty)
                    }
                }
                
                Section {
                    Text("MAC формат: XX:XX:XX:XX:XX:XX или XXXXXXXXXXXX")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Редактировать")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        saveComputer()
                    }
                    .disabled(name.isEmpty || macAddress.isEmpty)
                }
            }
            .alert("Ошибка", isPresented: $showingError) {
                Button("ОК", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
        }
    }
    
    private func testSSHConnection() async {
        guard !ipAddress.isEmpty, !sshUsername.isEmpty else {
            errorMessage = "Нужны IP-адрес и имя пользователя"
            showingError = true
            return
        }
        
        isTestingConnection = true
        
        let sshManager = SSHManager()
        
        do {
            if sshAuthType == .password {
                _ = try await sshManager.connect(
                    host: ipAddress,
                    username: sshUsername,
                    password: sshPassword
                )
            } else {
                _ = try await sshManager.connect(
                    host: ipAddress,
                    username: sshUsername,
                    keyPath: sshKeyPath
                )
            }
            
            errorMessage = "✅ SSH-подключение успешно"
            showingError = true
            sshManager.disconnect()
        } catch {
            errorMessage = "❌ Ошибка подключения: \(error.localizedDescription)"
            showingError = true
        }
        
        isTestingConnection = false
    }
    
    private func saveComputer() {
        let formattedMAC = MACAddressValidator.format(macAddress)
        
        guard MACAddressValidator.isValid(formattedMAC) else {
            errorMessage = "Некорректный формат MAC-адреса"
            showingError = true
            return
        }
        
        guard let portNumber = UInt16(port) else {
            errorMessage = "Неверное имя порта"
            showingError = true
            return
        }
        
        guard let idx = computers.firstIndex(where: { $0.id == computer.id }) else {
            errorMessage = "Устройство не найдено"
            showingError = true
            return
        }
        
        let updatedComputer = Computer(
            id: computer.id,
            name: name,
            macAddress: formattedMAC,
            ipAddress: ipAddress,
            broadcastAddress: broadcastAddress.isEmpty ? "255.255.255.255" : broadcastAddress,
            port: portNumber,
            iconName: selectedIcon,
            sshEnabled: sshEnabled,
            sshAuthType: sshAuthType,
            sshUsername: sshUsername,
            sshPassword: sshPassword,
            sshKeyPath: sshKeyPath
        )
        
        computers[idx] = updatedComputer
        saveToStorage()
        dismiss()
    }
    
    private func saveToStorage() {
        guard let encoded = try? JSONEncoder().encode(computers) else { return }
        UserDefaults.standard.set(encoded, forKey: "computers")
    }
}

#Preview {
    ContentView()
}

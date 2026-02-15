# HomeAssistants

Приложение для удаленного управления компьютерами через Wake-on-LAN и SSH.

## Возможности

- **Wake-on-LAN (WoL)** - включение компьютеров по сети
- **SSH управление** - выключение и перезагрузка через SSH
- **HTTP команды** - поддержка HTTP API для выключения/перезагрузки
- **Групповые операции** - включить/выключить все компьютеры
- **Локальное хранение** - данные хранятся локально

## Требования

- macOS 13.0+
- Xcode 15.0+

## Установка

1. Клонировать репозиторий
2. Открыть `homeassistants.xcodeproj` в Xcode
3. Собрать и запустить проект

## Настройка компьютеров

### Wake-on-LAN

См. [WOL_SETUP.md](docs/WOL_SETUP.md)

### SSH

См. [SSH_SETUP.md](docs/SSH_SETUP.md)

## Архитектура

```
homeassistants/
├── ContentView.swift       # Main UI
├── Computer.swift          # Model
├── homeassistantsApp.swift # App entry
├── Services/
│   ├── WakeOnLanService.swift
│   ├── ShutdownService.swift
│   ├── Logger.swift
│   ├── SSHError.swift
│   └── MockSSHManager.swift
└── Tests/
    ├── SSHManagerTests.swift
    └── IntegrationTests.swift
```

## Лицензия

MIT

# wakedeck

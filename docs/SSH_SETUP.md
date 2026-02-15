# Настройка SSH

## macOS

### Включение удаленного входа

1. Откройте **Системные настройки** → **Общие** → **Удаленный вход**
2. Включите "Удаленный вход"
3. Разрешите доступ для нужных пользователей

### Или через терминал

```bash
# Включить SSH
sudo systemsetup -setremotelogin on

# Проверить статус
sudo systemsetup -getremotelogin

# Выключить SSH
sudo systemsetup -setremotelogin off
```

### Настройка sudo без пароля

Для выключения компьютера через SSH нужно настроить sudo без пароля:

```bash
sudo visudo
```

Добавьте в конец файла (замените `username` на ваше имя пользователя):

```
username ALL=(ALL) NOPASSWD: /sbin/shutdown, /sbin/reboot, /usr/bin/osascript
```

## Linux (Ubuntu/Debian)

### Установка и запуск SSH

```bash
# Установить OpenSSH сервер
sudo apt update
sudo apt install openssh-server

# Включить и запустить
sudo systemctl enable ssh
sudo systemctl start ssh

# Проверить статус
sudo systemctl status ssh
```

### Настройка sudo без пароля

```bash
sudo visudo
```

Добавьте строку:

```
username ALL=(ALL) NOPASSWD: /sbin/shutdown, /sbin/reboot, /usr/sbin/shutdown, /usr/sbin/reboot
```

### SSH ключи (рекомендуется)

#### Генерация ключа

```bash
# На Mac
ssh-keygen -t rsa -b 4096 -C "your_email@example.com"

# Или ed25519 (рекомендуется)
ssh-keygen -t ed25519 -C "your_email@example.com"
```

#### Копирование ключа на сервер

```bash
ssh-copy-id username@192.168.1.100
```

Или вручную:

```bash
# На Mac
cat ~/.ssh/id_rsa.pub

# На удаленном сервере
mkdir -p ~/.ssh
chmod 700 ~/.ssh
touch ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
# Добавьте содержимое публичного ключа
```

## Windows (через OpenSSH)

### Установка OpenSSH Server

1. Откройте **Параметры** → **Приложения** → **Дополнительные компоненты**
2. Нажмите "Добавить компонент"
3. Установите "OpenSSH Server"

### Запуск службы

```powershell
# Запуск
Start-Service sshd

# Автозапуск
Set-Service -Name sshd -StartupType Automatic

# Проверить статус
Get-Service sshd
```

### Настройка sudo (через Cygwin или WSL)

Рекомендуется использовать WSL или Cygwin для полноценной поддержки SSH.

## Подключение из приложения

### Требования к данным

1. **IP Address** - локальный IP компьютера (например, `192.168.1.100`)
2. **Username** - имя пользователя SSH
3. **Password** - пароль ИЛИ
4. **SSH Key Path** - путь к приватному ключу

### Пример настроек

```
IP: 192.168.1.100
Username: admin
Auth: Password
Password: ********
```

Или с ключом:

```
IP: 192.168.1.100  
Username: admin
Auth: SSH Key
Key Path: ~/.ssh/id_rsa
```

## Тестирование подключения

### Из терминала macOS

```bash
# С паролем
ssh admin@192.168.1.100

# С ключом
ssh -i ~/.ssh/id_rsa admin@192.168.1.100

# Тест выполнения команды
ssh admin@192.168.1.100 "echo test"
```

### Тест выключения

```bash
# macOS
ssh admin@192.168.1.100 "osascript -e 'tell app \"System Events\" to shut down'"

# Linux
ssh admin@192.168.1.100 "sudo shutdown -h now"

# Linux с настроенным sudo без пароля
ssh admin@192.168.1.100 "sudo shutdown -h now"
```

## Устранение проблем

### "Connection refused"

- Проверьте, что SSH запущен
- Проверьте брандмауэр: `sudo ufw allow ssh`

### "Permission denied"

- Проверьте логин и пароль
- Проверьте права на ~/.ssh и authorized_keys
- Проверьте ключ: `ssh -v -i ~/.ssh/key user@host`

### "sudo: no tty present"

- Настройте sudo без пароля (см. выше)

### "Host key verification failed"

- Добавьте ключ хоста: `ssh-keyscan 192.168.1.100 >> ~/.ssh/known_hosts`

## Безопасность

1. Используйте SSH ключи вместо паролей
2. Ограничьте доступ по IP в firewall
3. Используйте нестандартный порт
4. Регулярно обновляйте SSH
5. Отключите root登录

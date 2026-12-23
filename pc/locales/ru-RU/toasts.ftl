### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] Снят { $count } лайк
    [few] Снято { $count } лайка
    [many] Снято { $count } лайков
   *[other] Снято { $count } лайка
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Не удалось воспроизвести на { $name }: { $reason }
airplay-unreachable = до него не удалось достучаться
airplay-busy = он занят воспроизведением с другого устройства
airplay-needs-pairing = он просит пароль или сопряжение, а это пока не поддерживается
airplay-pairing-refused = он отказался сопрягаться (на Apple TV в Настройки › AirPlay и HomeKit › Разрешить доступ должно быть «Все в одной сети»)
airplay-no-clock = он не прислал свои часы (брандмауэр может блокировать UDP-порты 319 и 320)
airplay-clock-ports = его часы идут по UDP-портам 319 и 320, которые заняты другим приложением (другим приложением AirPlay или службой PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = его часы идут по UDP-портам 319 и 320, которые Linux оставляет root (разрешите их командой "sudo sysctl net.ipv4.ip_unprivileged_port_start=319" или дайте приложению CAP_NET_BIND_SERVICE), либо их занимает другое приложение
airplay-failed = что-то пошло не так
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Колонка AirPlay пропала
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = не запускает воспроизведение (если колонка в стереопаре или группе, выберите её)
cast-unreachable = не удалось подключиться к этому компьютеру (возможно, мешает брандмауэр)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Связь с колонкой Chromecast потеряна

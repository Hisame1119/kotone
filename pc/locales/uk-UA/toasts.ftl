### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] Знято { $count } вподобайку
    [few] Знято { $count } вподобайки
    [many] Знято { $count } вподобайок
   *[other] Знято { $count } вподобайки
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Не вдалося відтворити на { $name }: { $reason }
airplay-unreachable = до нього не вдалося достукатися
airplay-busy = він зайнятий відтворенням з іншого пристрою
airplay-needs-pairing = він просить пароль або з’єднання, а це ще не підтримується
airplay-pairing-refused = він відмовився з’єднуватися (на Apple TV у Параметри › AirPlay і HomeKit › Дозволити доступ має бути «Будь-хто в тій самій мережі»)
airplay-no-clock = він не надіслав свій годинник (брандмауер може блокувати UDP-порти 319 і 320)
airplay-clock-ports = його годинник іде через UDP-порти 319 і 320, які зайняті іншим застосунком (іншим застосунком AirPlay або службою PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = його годинник іде через UDP-порти 319 і 320, які Linux лишає root (дозвольте їх командою "sudo sysctl net.ipv4.ip_unprivileged_port_start=319" або дайте застосунку CAP_NET_BIND_SERVICE), або їх займає інший застосунок
airplay-failed = щось пішло не так
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Колонку AirPlay втрачено
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = не запускає відтворення (якщо колонка в стереопарі або групі, виберіть її)
cast-unreachable = не вдалося зв’язатися з цим комп’ютером (можливо, блокує брандмауер)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Втрачено зв’язок із колонкою Chromecast

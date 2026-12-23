### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] { $count } Like entfernt
   *[other] { $count } Likes entfernt
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Wiedergabe auf { $name } nicht möglich: { $reason }
airplay-unreachable = es war nicht erreichbar
airplay-busy = es spielt gerade von einem anderen Gerät
airplay-needs-pairing = es verlangt ein Passwort oder eine Kopplung, was noch nicht unterstützt wird
airplay-pairing-refused = es wollte sich nicht koppeln (bei einem Apple TV muss unter Einstellungen › AirPlay und HomeKit › Zugriff erlauben „Jeder im selben Netzwerk“ stehen)
airplay-no-clock = es hat seine Uhr nicht gesendet (eine Firewall blockiert möglicherweise die UDP-Ports 319 und 320)
airplay-clock-ports = seine Uhr läuft über die UDP-Ports 319 und 320, die eine andere App benutzt (eine andere AirPlay-App oder ein PTP-Dienst)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = seine Uhr läuft über die UDP-Ports 319 und 320, die Linux root vorbehält (erlauben mit "sudo sysctl net.ipv4.ip_unprivileged_port_start=319" oder der App CAP_NET_BIND_SERVICE geben), oder eine andere App benutzt sie
airplay-failed = etwas ist schiefgelaufen
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Verbindung zum AirPlay-Lautsprecher verloren
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = es startet die Wiedergabe nicht (wenn es Teil eines Stereopaars oder einer Gruppe ist, wähle stattdessen diese)
cast-unreachable = es konnte diesen Computer nicht erreichen (möglicherweise blockiert eine Firewall)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Verbindung zum Chromecast-Lautsprecher verloren

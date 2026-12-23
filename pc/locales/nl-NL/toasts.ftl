### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] { $count } like verwijderd
   *[other] { $count } likes verwijderd
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Afspelen op { $name } lukt niet: { $reason }
airplay-unreachable = het was niet bereikbaar
airplay-busy = het is bezig met afspelen vanaf een ander apparaat
airplay-needs-pairing = het wil een wachtwoord of een koppeling, en dat wordt nog niet ondersteund
airplay-pairing-refused = het wilde niet koppelen (op een Apple TV moet Instellingen › AirPlay en HomeKit › Toegang toestaan op iedereen op hetzelfde netwerk staan)
airplay-no-clock = het stuurde zijn klok niet (een firewall blokkeert mogelijk UDP-poorten 319 en 320)
airplay-clock-ports = zijn klok komt binnen op UDP-poorten 319 en 320, die een andere app gebruikt (een andere AirPlay-app of een PTP-dienst)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = zijn klok komt binnen op UDP-poorten 319 en 320, die Linux voor root bewaart (sta ze toe met "sudo sysctl net.ipv4.ip_unprivileged_port_start=319", of geef de app CAP_NET_BIND_SERVICE), of een andere app gebruikt ze
airplay-failed = er ging iets mis
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = AirPlay-speaker kwijt
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = het start het afspelen niet (als het in een stereopaar of groep zit, kies die dan)
cast-unreachable = het kon deze computer niet bereiken (mogelijk blokkeert een firewall het)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Verbinding met Chromecast-luidspreker verloren

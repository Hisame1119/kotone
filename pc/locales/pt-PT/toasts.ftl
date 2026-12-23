### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] Removido { $count } gosto
   *[other] Removidos { $count } gostos
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Não foi possível tocar em { $name }: { $reason }
airplay-unreachable = não deu para alcançar
airplay-busy = está ocupado a tocar de outro aparelho
airplay-needs-pairing = pede uma palavra-passe ou um pareamento, que ainda não são suportados
airplay-pairing-refused = não quis parear (num Apple TV, Ajustes › AirPlay e HomeKit › Permitir acesso precisa estar em qualquer pessoa na mesma rede)
airplay-no-clock = não enviou o relógio (um firewall pode estar a bloquear as portas UDP 319 e 320)
airplay-clock-ports = o relógio dele usa as portas UDP 319 e 320, que outro app está a usar (outro app de AirPlay ou um serviço PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = o relógio dele usa as portas UDP 319 e 320, que o Linux reserva para o root (libere com "sudo sysctl net.ipv4.ip_unprivileged_port_start=319", ou dê à aplicação CAP_NET_BIND_SERVICE), ou outro app está a usar
airplay-failed = algo deu errado
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = O altifalante AirPlay caiu
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = não inicia a reprodução (se estiver num par estéreo ou grupo, escolha esse grupo)
cast-unreachable = não conseguiu contactar este computador (uma firewall pode estar a bloquear)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Ligação ao altifalante Chromecast perdida

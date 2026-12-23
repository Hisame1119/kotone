### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] Se quitó { $count } me gusta
   *[other] Se quitaron { $count } me gusta
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = No se pudo reproducir en { $name }: { $reason }
airplay-unreachable = no se pudo alcanzar
airplay-busy = está ocupado reproduciendo desde otro dispositivo
airplay-needs-pairing = pide una contraseña o un emparejamiento, que aún no están admitidos
airplay-pairing-refused = no quiso emparejarse (en un Apple TV, Ajustes › AirPlay y HomeKit › Permitir acceso debe estar en cualquiera de la misma red)
airplay-no-clock = no envió su reloj (un cortafuegos puede estar bloqueando los puertos UDP 319 y 320)
airplay-clock-ports = su reloj usa los puertos UDP 319 y 320, que está usando otra app (otra app de AirPlay o un servicio PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = su reloj usa los puertos UDP 319 y 320, que Linux reserva para root (permítelos con "sudo sysctl net.ipv4.ip_unprivileged_port_start=319", o dale a la app CAP_NET_BIND_SERVICE), u otra app los está usando
airplay-failed = algo salió mal
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Se perdió el altavoz AirPlay
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = no inicia la reproducción (si está en un par estéreo o grupo, elígelo en su lugar)
cast-unreachable = no pudo conectar con este equipo (puede que un cortafuegos lo esté bloqueando)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Se perdió el altavoz Chromecast

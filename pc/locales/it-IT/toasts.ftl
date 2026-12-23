### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] Rimosso { $count } «Mi piace»
   *[other] Rimossi { $count } «Mi piace»
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Impossibile riprodurre su { $name }: { $reason }
airplay-unreachable = non era raggiungibile
airplay-busy = è occupato a riprodurre da un altro dispositivo
airplay-needs-pairing = chiede una password o un abbinamento, non ancora supportati
airplay-pairing-refused = non ha voluto abbinarsi (su una Apple TV, Impostazioni › AirPlay e HomeKit › Consenti accesso deve essere chiunque sulla stessa rete)
airplay-no-clock = non ha inviato il suo orologio (un firewall potrebbe bloccare le porte UDP 319 e 320)
airplay-clock-ports = il suo orologio usa le porte UDP 319 e 320, già usate da un’altra app (un’altra app AirPlay o un servizio PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = il suo orologio usa le porte UDP 319 e 320, che Linux riserva a root (consentile con "sudo sysctl net.ipv4.ip_unprivileged_port_start=319", oppure dai all’app CAP_NET_BIND_SERVICE), o le sta usando un’altra app
airplay-failed = qualcosa è andato storto
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Diffusore AirPlay perso
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = non avvia la riproduzione (se fa parte di una coppia stereo o di un gruppo, scegli quello)
cast-unreachable = non è riuscito a raggiungere questo computer (un firewall potrebbe bloccarlo)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Connessione all’altoparlante Chromecast persa

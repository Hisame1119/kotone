### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { RO_PLURAL($count) ->
    [one] Ai retras o apreciere
    [few] Ai retras { $count } aprecieri
   *[other] Ai retras { $count } de aprecieri
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Redarea pe { $name } a eșuat: { $reason }
airplay-unreachable = dispozitivul nu a putut fi contactat
airplay-busy = dispozitivul redă deja de pe alt dispozitiv
airplay-needs-pairing = necesită o parolă sau asocierea, opțiuni încă indisponibile
airplay-pairing-refused = asocierea a eșuat (pe Apple TV, în Configurări › AirPlay și HomeKit › Permite accesul, alege toate persoanele din aceeași rețea)
airplay-no-clock = nu a trimis datele de sincronizare (este posibil ca un firewall să blocheze porturile UDP 319 și 320)
airplay-clock-ports = datele de sincronizare sosesc pe porturile UDP 319 și 320, folosite de altă aplicație AirPlay sau de un serviciu PTP
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = datele de sincronizare sosesc pe porturile UDP 319 și 320, rezervate de Linux pentru root (permite accesul cu „sudo sysctl net.ipv4.ip_unprivileged_port_start=319” sau acordă aplicației CAP_NET_BIND_SERVICE) ori folosite de altă aplicație
airplay-failed = a apărut o eroare
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = S-a pierdut conexiunea cu boxa AirPlay
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = redarea nu pornește (dacă boxa face parte dintr-o pereche stereo sau dintr-un grup, selectează perechea sau grupul)
cast-unreachable = nu s-a putut conecta la acest computer (este posibil ca un firewall să blocheze conexiunea)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = S-a pierdut conexiunea cu boxa Chromecast

toast-lyrics-saved = Versuri salvate
toast-lyrics-reset-failed = Nu s-au putut reseta versurile

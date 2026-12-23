### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] הוסר לייק אחד
    [two] הוסרו שני לייקים
   *[other] הוסרו { $count } לייקים
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = לא ניתן להפעיל ב-{ $name }: { $reason }
airplay-unreachable = לא ניתן להתחבר אליו
airplay-busy = הוא תפוס בהפעלה ממכשיר אחר
airplay-needs-pairing = הוא דורש סיסמה או צימוד, שעדיין אינם נתמכים
airplay-pairing-refused = הוא סירב להתחבר (ב-Apple TV יש להגדיר Settings › AirPlay and HomeKit › Allow Access לכל מי שנמצא באותה רשת)
airplay-no-clock = הוא לא שלח את השעון שלו (ייתכן שחומת אש חוסמת את יציאות UDP 319 ו-320)
airplay-clock-ports = השעון שלו מגיע ביציאות UDP 319 ו-320, שאפליקציה אחרת משתמשת בהן (אפליקציית AirPlay אחרת, או שירות PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = השעון שלו מגיע ביציאות UDP 319 ו-320, ש-Linux שומרת למשתמש root (אפשר לאפשר אותן באמצעות "sudo sysctl net.ipv4.ip_unprivileged_port_start=319", או להעניק לאפליקציה את CAP_NET_BIND_SERVICE), או שאפליקציה אחרת משתמשת בהן
airplay-failed = משהו השתבש
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = החיבור לרמקול AirPlay אבד
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = הוא לא מתחיל להשמיע (אם הוא חלק מזוג סטריאו או מקבוצה, כדאי לבחור אותם במקומו)
cast-unreachable = הוא לא הצליח להתחבר למחשב הזה (ייתכן שחומת אש חוסמת אותו)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = החיבור לרמקול Chromecast אבד

### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [zero] لم تتم إزالة أي إعجاب
    [one] تمت إزالة إعجاب واحد
    [two] تمت إزالة إعجابين
    [few] تمت إزالة { $count } إعجابات
    [many] تمت إزالة { $count } إعجابًا
   *[other] تمت إزالة { $count } إعجاب
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = تعذّر التشغيل على { $name }: { $reason }
airplay-unreachable = تعذّر الوصول إليه
airplay-busy = مشغول بالتشغيل من جهاز آخر
airplay-needs-pairing = يريد كلمة مرور أو اقترانًا، وهذا غير مدعوم بعد
airplay-pairing-refused = رفض الاقتران (على Apple TV يجب أن يكون الإعدادات › AirPlay وHomeKit › السماح بالوصول على أي شخص في الشبكة نفسها)
airplay-no-clock = لم يُرسل ساعته (قد يحجب جدار حماية منفذي UDP 319 و320)
airplay-clock-ports = تأتي ساعته عبر منفذي UDP 319 و320، ويستعملهما تطبيق آخر (تطبيق AirPlay آخر، أو خدمة PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = تأتي ساعته عبر منفذي UDP 319 و320، ويحجزهما Linux للجذر (اسمح بهما عبر "sudo sysctl net.ipv4.ip_unprivileged_port_start=319"، أو امنح التطبيق CAP_NET_BIND_SERVICE)، أو يستعملهما تطبيق آخر
airplay-failed = حدث خطأ ما
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = فُقد مكبّر AirPlay
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = لن يبدأ التشغيل (إذا كان ضمن زوج ستيريو أو مجموعة، اخترها بدلاً من ذلك)
cast-unreachable = تعذّر عليه الوصول إلى هذا الجهاز (قد يحظره جدار الحماية)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = فُقد الاتصال بمكبّر صوت Chromecast

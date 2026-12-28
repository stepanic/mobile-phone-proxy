# Mac kao proxy čvor (2026-12-28)

Uporaba je u [README-u](../README.md), odjeljak *macOS*. Ovdje su razlozi,
zamke i ono što još nije provjereno.

## Odluke

- **Go izvor iz `windows/`, bez Swift aplikacije.** Protokol je isti, a Mac
  nema mobilno sučelje na koje bi se izlaz vezao.
- **Zadano sluša samo na Tailscale adresi.** Proxy nema autentikaciju i trajno
  radi, pa bi na `0.0.0.0` bio otvoren svakoj mreži na koju se laptop spoji.
  Telefoni slušaju na svim sučeljima.
- **LaunchAgent, ne LaunchDaemon.** Ne traži sudo. Cijena: radi tek kad je
  korisnik prijavljen na desktop.
- Adresa se zapisuje u plist pri instalaciji. Ako se Tailscale IP promijeni,
  treba ponovno pokrenuti `install`.

## Zamke

- `launchctl bootout` se vrati prije nego što posao nestane, a prerani
  `bootstrap` može pasti. Skripta zato čeka.
- Binarku treba zamijeniti (`rm` pa `cp`), ne prepisati: macOS može ubiti
  potpisanu binarku promijenjenu na mjestu.
- Log pri pokretanju ispisuje URL za svako sučelje, i kad proxy sluša samo na
  jednom. Mjerodavan je redak `listening on`.

## Provjereno, na jednom Macu

HTTP, HTTPS, ponovna instalacija s drugim portom, povratak nakon `pkill`,
odbijena veza preko LAN adrese te instalacija iz paketa bez Go-a u `PATH`-u.

Preuzimanje 90 MB: 109 MB/s kroz proxy, 110 MB/s izravno. Klijent i proxy bili
su na istom Macu, pa broj pokazuje da proxy ne koči, **ne** i brzinu između
dva Maca.

## Otvoreno

- Veza i brzina između dva Maca preko tailneta.
- `deploy` preko stvarnog SSH-a (provjereni su samo pakiranje i instalacija).
- Ponašanje nakon restarta Maca, sa spuštenim poklopcem i uz uključen macOS
  vatrozid.

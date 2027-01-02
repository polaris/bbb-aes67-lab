// Systemhandbuch: AES67 auf dem BeagleBone Black.
// Build: typst compile docs/handbuch/handbuch.typ
// The lab journal with all measurements is docs/aes67.md.

#import "vorlage.typ": *

#show: handbuch.with(
  titel: "AES67 auf dem BeagleBone Black",
  untertitel: "Systemhandbuch",
  autor: "Jan Deinhard",
  datum: "Dezember 2026",
)

#include "kapitel/01-ueberblick.typ"
#include "kapitel/02-aes67.typ"
#include "kapitel/03-zeit.typ"
#include "kapitel/04-netz.typ"
#include "kapitel/05-plattform.typ"
#include "kapitel/06-architektur.typ"
#include "kapitel/07-programme.typ"
#include "kapitel/08-echtzeit.typ"
#include "kapitel/09-funde.typ"
#include "kapitel/10-ausblick.typ"
#include "kapitel/11-zephyr.typ"
#include "kapitel/12-antworten.typ"

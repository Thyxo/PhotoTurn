# PhotoTurn (Billedet vender sig)

Falsk Fotos-app til iPhone. Tilskueren bladrer til en hvilken som helst dato i dine billeder, åbner et foto af dig med et kort i hånden og holder fingeren på det. Billedet bliver levende, og du vender deres kort.

Du optager **ét** kort **én** gang. Appen følger kortet gennem optagelsen og skifter forsiden ud, så det bliver til alle 52 kort (og til ord på et blankt kort).

## Installér

SideStore-source: `https://raw.githubusercontent.com/Thyxo/PhotoTurn/main/sidestore/apps.json`

## Optagelsen

1. Tag et sort kort med få tegn, fx klør 2. Røde kort kan efterlade et svagt rødt skær.
2. Slå Live til i Kamera, og hold bagsiden mod kameraet. En video på højst 5 sekunder kan også bruges.
3. Tag billedet, og vend kortet med det samme bagefter. Et Live Photo optager kun 1,5 sekund efter trykket.
4. Hold forsiden stille i et halvt sekund, og hold fingrene væk fra midten af kortet.
5. Åbn appen, hold ½ sekund på "Bibliotek", og vælg optagelsen. Lad appen være åben, til de 52 kort er lavet.

## Tricket

| | Denne app | Ægte Fotos |
|---|---|---|
| Hvor | Kopi af Fotos med alle dine egne billeder | iPhonens egen Fotos |
| Dato | Følger: billedet ligger dér, hvor tilskueren bladrer hen. Eller en valgt dato | Den valgte dato |
| Kort | Skjult liste, hjemmeskærm eller dine andre apps | Det samme |
| Bagefter | Intet at rydde op | "Fjern dem igen fra Fotos" (iOS spørger) |

- **Skjult liste:** hold ½ sekund på "Bibliotek". Tryk på kortet. Tandhjulet er indstillinger.
- **Falsk hjemmeskærm:** første swipe er værdien, næste swipe er kuløren, og Fotos-ikonet åbner appen.
- **Fra dine andre apps** (rummet `keys`): "hjerter konge 14. juni 2024" i Fake Google eller SecretKeys vælger både kort og dato. Tal fra SecretKeys' låseskærm (DDMM eller DDMMÅÅ) er en dato.

## Kendte grænser

- Motoren er prøvet på lavede klip og i en iPhone-simulator, endnu ikke på rigtige optagelser.
- Dækker en finger det meste af forsiden, eller er kortet meget sløret, kan hjørnerne sættes i hånden (Indstillinger).

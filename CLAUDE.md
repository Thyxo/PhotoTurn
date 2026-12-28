# CLAUDE.md

**PhotoTurn** ("Billedet vender sig", visningsnavn "Fotos"): falsk Fotos-app. Tilskueren finder et foto på en fri dato, holder fingeren på det, og performeren vender det nævnte kort i billedet. Én optagelse af ét kort bliver til et Live Photo pr. kort. Dansk UI. Se README.md.

Basis og fælles regler: https://github.com/Thyxo/Thyxo (guides/magi.md og guides/iphone-apps.md). Fotos-klonen, hjemmeskærmen og `CardSwap`/`CardMatch` kommer fra [RePhoto](https://github.com/Thyxo/RePhoto).

## Byg og udgiv

- iOS: `cd ios && xcodegen generate`. Test: `swiftc -O ios/PhotoTurn/Model/*.swift ios/Tests/main.swift -o /tmp/t && /tmp/t` (kører også på Linux).
- `.github/workflows/ios.yml`: alle branches bygger og tester; **kun `main`** laver Release og opdaterer `sidestore/apps.json`. **Hent `main` før du pusher** (CI committer selv). Hæv `MARKETING_VERSION` i `ios/project.yml` ved større ændringer.
- `.github/workflows/pipeline.yml`: hele motoren som Mac Catalyst (klip → sporing → kortskift → `PHLivePhoto` godtager parret). Resultatet ligger som artifact `motor`.
- Motoren uden Mac: `scripts/synth-clip.py ud KORT seed` laver et klip med kendte hjørner; `scripts/flip-demo.py klip.mp4 KH ud.mp4` kører sporing og kortskift (byg først `ios/Tests/Flip`, se filen).

## Arkitektur

- `ios/PhotoTurn/Model/` (ren Swift): `CardScan` + `CardMatch` finder og genkender kortet i ét billede; `FlipTrack` følger det som en stiv flade i rummet (`CardPose`, 6 tal) frem og tilbage; `FaceSwap` laver én `CardSwap` pr. billede og bruger fælles lys; `Wish`/`DateText` læser "hjerter konge 14. juni 2024"; `Placement` finder pladsen på en dato; `Follower` flytter billedet dér, hvor gitteret er på vej hen.
- `ios/PhotoTurn/Clip/` (AVFoundation uden UIKit): `ClipVideo` (ind: SDR, H.264, ≤ 1440 px; ud: mærkerne til Live Photo), `LiveStill` (JPEG med samme id), `ClipMaker` (analyse, og én film pr. kort).
- `App/Studio.swift`: optagelsen og de færdige film (Application Support/Klip). `App/Trick.swift`: det valgte kort. `App/AppState.swift`: biblioteket, pladsen, relæ, ægte Fotos.
- `Library/RealPhotos.swift`: hele dit bibliotek. `src` < 0 = eget foto (ældste = -1), ≥ 0 = puljen, `trickSrc` = billedet med kortet.
- `Views/ZoomPhoto.swift`: hold fingeren = afspil. `Settings.hold`: appens egen afspiller, der fryser på forsiden; ellers `PHLivePhotoView`. `Views/Chooser.swift` = skjult liste, `SecretPanel` = indstillinger, `FrameEditor` = hjørner i hånden.
- Relæ (læser kun): `kort {card|q, at}`, `google {q, at}`, `force {name, at}`, `lock {digits, done, own, at}`. "Send" i indstillinger skriver `kort`.

## Hemmelig styring

- Hold 0,5 sek. på "Bibliotek" = skjult liste. Tandhjulet dér = indstillinger. Hjemmeskærm: 3 tryk på et tomt sted = skjult liste.

## Nemme at ødelægge

- **Stillbilledet er det samme for alle kort** (bagsiden). Et kortvalg må aldrig ændre noget synligt; kun filmen skifter.
- Alle film og `still.jpg` har samme Live Photo-id (`Studio.Meta.id`). Uden id i begge filer og sporet `still-image-time` afviser iOS parret.
- Pladserne i gitteret må ikke rykke sig, mens et billede ses (`compose` venter på `viewerIndex == nil`). "Følger" **erstatter** et foto i stedet for at skubbe de andre.
- `Follower` må kun bruge felter, der ikke ses, og ikke lange rul (så dukker det samme foto op igen og igen).
- Optagelsen selv og det, der er lagt i ægte Fotos, skjules i appens bibliotek (`reloadLibrary`).
- `FlipTrack`: mindst 60 % af kortet skal kunne ses, ellers løber sporingen ind på bagsiden. `covered()` skelner finger fra skævt tryk; almindelige robuste vægte smider det skæve tryk væk, og hjørnerne bliver 5-8 px forkerte.
- `CardSwap(motion:)`: nyt tryk sløres som bevægelsen, og masken om det gamle tryk udvides tilsvarende.
- Videokodning stopper, når appen er i baggrunden; `Studio.run` venter og prøver igen.
- `ClipVideo.normalize` læser billederne råt og klipper selv til det synlige udsnit (clean aperture). `AVMutableVideoComposition` gav en sort stribe og en forskudt film på en ægte iPhone-optagelse.
- Fotoet og filmen har ikke samme udsnit: `StillFit` finder filmens plads i fotoet; `ZoomPhoto` starter filmen dér og ved `info.still` (ikke fra 0), ellers ses to kort oven på hinanden.
- `CardSwap.wholeFinger`: når det gamle kort er kendt, er alt ved fingeren, der ikke passer med dets tryk, også finger (mørk eller blank neglelak). Prøves med `NEGLE=1 scripts/synth-clip.py`.
- Ændres klargøringen, så hæv `Studio.version`: så gøres optagelsen klar igen uden at skulle tages om.
- Skrifter og ikoner: commit aldrig fonte. Ikonet er Mosaiks/RePhotos; generér det aldrig på ny.

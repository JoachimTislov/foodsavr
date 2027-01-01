## 2027-01-01

- Modale flyter som Datofest lageret ditt, Importer, Skann utløp og Skann kvittering åpner nå som en dialog med fast størrelse på mellomstore og brede skjermer, på samme måte som Legg til produkt, i stedet for å strekke seg over hele bredden; telefoner beholder helskjermsvisningen.
- Sletting av kontoen verifiserer nå identiteten din ved første forsøk, så den mislykkes ikke lenger med en feil om nylig pålogging som krevde et nytt forsøk; avbryter du verifiseringen eller skriver inn feil passord, avbrytes slettingen med en tydelig melding.
- Oppretting eller endring av navn på en samling eller handleliste viser nå en synlig plassholder i tittelfeltet: «Handleliste» for handlelister og «Navn på beholdning» for beholdninger, i stedet for en tom understrek.
- Skannehandlinger (kvittering, strekkode og utløpsdato) skjules nå på plattformer uten brukbart kamera, for eksempel skrivebord, i stedet for å vise deaktiverte knapper som fører til en «ingen kamera tilgjengelig»-skjerm.
- Innstillinger holder nå dashbordhandlinger, moduler og modusbryterne i sync: en dashbordhandling hvis modul er slått av vises som av og er deaktivert til modulen er tilbake, og Moduler merker når den aktive modusforhåndsinnstillingen skjuler grensesnittet til en modul.
- Innstillinger → Modusbytte har nå Vis modusknapp-bryteren (flyttet fra Funksjonalitet), og menyen til den flytende modusknappen har en Skjul modusknapp-handling, slik at modusbytteren kan skjules og vises igjen uten å forlate den.
- Språk-, tema- og logg ut-kontrollene i sidestolpen danner nå en ryddig linje nederst i navigasjonsfeltet: en horisontal rad på det brede feltet og en sentrert stakk på det sammenfalte feltet, og sidestolpens øvre høyre hjørne er nå kvadratisk.
- Endre e-post vises nå bare for kontoer med passord; kontoer som kun bruker en ekstern innlogging (for eksempel Google) legger først til et passord via handlingen Legg til passord på profilen.
- På skrivebord viser den tomme inventar-kickstarten nå "Legg til produkt" i stedet for "Skann strekkode" når enheten ikke har kamera, og "Lim inn en handleliste" på dashbordet åpner nå hurtigimport-dialogen direkte i stedet for hele Import-skjermen.
- Hurtighandlinger på dashbordet inneholder ikke lenger Eksporter, Ny handleliste eller Nytt lager; dataeksport ligger fortsatt i Innstillinger (og i skrivebeskyttet modus), og oppretting av lister eller lagre tilbys fortsatt der dashbordet allerede tilbyr det. Aktivitetsknappen heter nå «Se aktivitet».

## 2026-12-31

- En egen Produkt-fane viser nå dine personlige basisprodukter (inkludert produkter uten lager) separat fra utløpsoppfølging og den delte katalogen, med et skrivebeskyttet lagerantall per produkt.
- Handlelisterader viser ikke lenger en trepunktsmeny etter hver rad; handlingene ligger nå i hurtigmenyen ved langt trykk/høyreklikk, og en Velg-bryter i listens handlingsfelt går nå inn i valgmodus.
- Sjekk beholdning (fra skanneskjermen) slår én vare opp etter strekkode eller navn, kun lesing: den viser antall og første utløpsdato du allerede har registrert, eller «Ikke registrert», og legger aldri til noe av seg selv.
- Utløpsmodus åpner nå en frittstående utløpsvisning med varer som utløper snart og utløpte varer, gjennomgang av estimerte datoer og registrering av utløp, uten å vise administrasjon av personlige produkter.
- Oppdateringsbanneret på nett vises nå bare når appkoden faktisk er endret, ikke etter hver ny utrulling av dokumentasjon eller CI-endringer.
- Innstillinger skiller nå Moduser, Moduler og Funksjonalitet i tre tydelige deler, hver med en forklaring av hva den styrer: en modus endrer bare hvilke overflater som vises, å skjule en modul slår av grensesnittet og API-tilgangen, og Funksjonalitet inneholder de individuelle bryterne.
- Pålogging og konto-kobling med Facebook er nå aktivert i Beta-produksjonsbygget.
- Dataeksport (CSV og JSON) i Innstillinger fungerer nå på mobil også: filen åpnes i systemets deleark i stedet for å bare lastes ned i nettappen.

## 2026-12-27

- Innstillinger → Modusbytte lar deg lagre opptil tre egendefinerte modi, for eksempel Fryselager, som åpner lager, handleliste eller holdbarhet med et lagret filter. Sletting av en egendefinert modus kan angres.
- Innstillinger lar deg nå velge, sortere og slå modi av eller på og velge side for den flytende modusknappen og startmodus. Sidemenyen og den flytende modusknappen følger den rekkefølgen med en gang.
- Kompakte og mellomstore vinduer bytter nå modus med en flytende modusknapp i stedet for bunnlinjen eller skinnen, og skinnen starter på utvidede vinduer. Rulling ned trekker knappen inn til et ikon, og Innstillinger → Funksjonalitet kan skjule den.
- Innstillinger er nå én side: alle delene (konto, utseende, funksjonalitet, data og tilkoblinger, og Om) ligger i én sentrert kolonne på alle vindusstørrelser.
- Listefiltre og sortering ligger nå over søkefeltet, rader har jevn 60–64 px høyde med 48 px trykkflater, og tomme filtrerte lister viser hvor mange varer som finnes.
- Dashbordet tilpasser seg modulene du har slått på: første gangs bruk skjuler tomme innsiktsfliser, teksten nevner varer, datoer og antall, og når redigeringsmoduler er av vises lagrede varer, sletting, JSON-eksport og en lenke til Innstillinger.
- En gjest som fortsetter med Google beholder nå samme konto og data. Hvis den Google-kontoen allerede tilhører noen andre, blir gjesteøkten stående og feilen vises.
- Angrede forbruk og kast teller ikke lenger enheter som er lagt tilbake i innsikt for matsvinn; bare enheter som ikke kunne legges tilbake, inngår i summene.
- Personlige produktsider viser nå husholdningens lagerpartier, historikk og en kataloglenke når strekkoden matcher et delt produkt. Katalogen lister delte produkter med husholdningens eierskap, og et katalogprodukt viser skrivebeskyttede fakta med Legg til på lager og Handleliste.
- Om i innstillinger åpner nå Lisenser for åpen kildekode, en søkbar liste over lisensene til pakkene som følger med appen, med filter for lisenstype.
- Knapper, chips og inputfelt endrer ikke lenger kanttykkelse ved peker eller tastaturfokus; bare fargen endres, så ingenting flytter seg mens du bruker dem.
- Handlinger i valgmodus og overskriftene på dashbordet (Min inventar, Handlelister) følger nå innstillingen din for handlingskant fra Innstillinger.
- Utløpsgjennomgang og kataloggjennomgang viser ikke lenger en ekstra tilbake-pil når brødsmulene allerede gir en vei tilbake.
- Brødsmuler følger nå modus-stien på alle vindusstørrelser: nestede sider på kompakt bredde viser en innebygd sti, og medium og utvidede vinduer beholder en fullbredde-linje med etikettene Dashbord, Lager, Katalog og Mine data.

## 2026-12-26

- Innstillinger samler nå Språk og Temamodus under Utseende og kombinerer Nyheter og Juridisk under Om, mens stegene for vinduet for utløper snart gjelder umiddelbart.
- Design-siden for hver kanal viser nå de oppdaterte målskjermene, inkludert landing, legg til produkt, samlet holdbarhet og produktkatalogen.
- Dagligvareintegrasjoner er nå synlige i Innstillinger → Funksjonalitet og Import når Medlemskort er slått på, slik at du kan koble til butikker uten å slå på skybasert kjøpssynkronisering.

## 2026-12-24

- Nye handlelister kan opprettes uten navn; listetittelen vises som «Handleliste» til du velger et navn.
- Manuelle avhuking på handlelisten kan angres med Angre-snackbar, som gjenoppretter varen og fjerner kjøpshistorikkoppføringen; kvitterings- og butikkkjøp kan ikke angres fra listen.
- Funksjonalitet i innstillinger tilbyr nå en app-modus som endrer hvilken navigasjon, hvilke dashbordseksjoner og hvilke hurtighandlinger du ser, uten å slå funksjoner av.
- Hver appkanal sitt Hosting-nettsted viser nå en designside og en statisk Widgetbook-katalog for den committen; tilbakemelding fra Widgetbook åpner et forhåndsutfylt GitHub-issue i stedet for e-post.
- Hosting-utrullinger for kanalene lykkes igjen, slik at design- og Widgetbook-sidene oppdateres med gjeldende commit.
- Import på dashbordet åpner nå en importvisning som lister kvitteringsskanning, strekkode, innlimt handleliste, katalogvalg, butikktilkoblinger og medlemskort. Funksjonalitet i innstillinger redigerer de samme butikktilkoblingene. Medlemskort på dashbordet vises bare på kompakt layout når en butikk er tilkoblet. Manuelle medlemsstrekkoder tilbys ikke lenger. Coop-kjøpshistorikk og medlemskoder går gjennom den valgfrie integrasjonsserveren.
- Import tilbyr nå Synkroniser kjøp når en tilkoblet butikk kan levere kjøpshistorikk. Godkjente linjer lagres i beholdningen, og linjer som må ses nærmere på, venter i gjennomgangen av medlemskjøp. Gjenværende manuelle medlemskort som er lagret på enheten, fjernes neste gang Medlemskort lastes.
- Lagt til synkronisering av Trumf-kvitteringer på tvers av Trumf-kjedene når den valgfrie integrasjonsserveren er konfigurert, samt valgfrie holdbarhets- og oppbevaringstemperaturhint fra butikk når åpne produktdatabaser mangler utløpsestimat.
- Android-appen bruker nå LettMat-navnet, løv-ikonet, lys og mørk splash-skjerm og en Medlemskort-snarvei på hjemskjermen, i tråd med nettappen.
- Skann- og legg til-handlingene for produktutløp brytes nå til neste linje på smale skjermer i stedet for å flyte over overskriftsraden.
- Lokale og publiserte nettbygg stempler nå en unik cache-id på service worker, slik at et nytt bygg erstatter den forrige hurtiglagrede appen ved neste lasting.
- Når du fjerner et lagret produkt fra en handleliste med sletteikonet, blir det borte også etter ny lasting, og Angre legger varen tilbake.
- Dashbordet viser ikke lenger et banner over Utgått-seksjonen, og brødsmulestien vises nå med en gang når du åpner Innstillinger i brede vinduer.

## 2026-12-22
- Lagt til støtte for Android-hjemmeskjermwidget for medlemskort (og delt mobilbro for widgeter), slik at du kan vise lagrede statiske EAN-13-strekkoder uten nett rett på hjemmeskjermen, bla mellom lagrede kort, åpne direktelenke til levende QR-koder med ett trykk, og få widgetdata automatisk slettet når du kobler fra en butikk eller logger ut.
- Lagt til en samlet visning for medlemskort i kassen (`/cards`) med hurtigtilgang fra dashbordet og PWA-snarvei, der du kan lagre statiske EAN-13-strekkoder lokalt uten nett, vise høy-kontrast strekkoder og utløpende QR-koder mens skjermen holdes våken, og falle tilbake til mellomlagrede strekkoder når roterende QR-koder er midlertidig utilgjengelige.
- Dagligvareintegrasjoner på mobil lar deg nå velge mellom å beholde butikktokener kun på telefonen (standard) eller slå på kryptert serversynkronisering etter å ha godkjent en tydelig informasjonsside, og nettappen/PWA viser nå direktetilkoblingsstatus fra serveren med frakobling og umiddelbar sletting av servertokener uten å lagre påloggingsdata i nettleseren.

## 2026-12-20

- Detaljsiden for en lageroppføring tilbyr ikke lenger redigering av produktet; produkter redigeres kun fra produktmodulen.
- Dashbordets Utgått-seksjon viser nå en beskjed som kan lukkes over de utgåtte produktene.
- Sletting av en gjestekonto fjerner nå innloggingen selv når dataoppryddingen mislykkes, og en mislykket sletting viser alltid en melding i stedet for å ikke gjøre noe.
- Flerskanningslisten holder nå den nyeste skanningen synlig nederst i stedet for å legge den under folden, og en vanskelig strekkodelesing foreslår nå lommelykt, deretter fokus, deretter manuell inntasting etter noen sekunder uten resultat.
- Valgmodus på handlelister viser ikke lenger to avkrysningsbokser på hver rad, og fullføring av en handletur sender ikke lenger fritekster til lageret; varer som ikke kunne flyttes navngis i resultatmeldingen og forblir avkrysset for et nytt forsøk.
- En flerskanning avbryter ikke lenger alle gjenstående rader når én strekkode ikke kan lagres; resultatet navngir de mislykkede radene og de forblir trykkbare for et nytt forsøk.

## 2026-12-19

- Bakervarer og tørrvarer som kjøpes fra en handleliste får nå en estimert utløpsdato, som andre kategorier.
- En strekkode som ingen registry kjenner viser nå skannetidspunktet i flerskanningslisten i stedet for bare sifre, registreringsskjemaet åpnes med et forhåndsutfylt navn bygget fra koden og skannetidspunktet, og utløpsdatofeltet leder beholdningsseksjonen når alle skannede enheter er udaterte.
- Produkter du har opprettet selv kan nå legges til i handlelister og lagre, justeres i antall og legges til på nytt fra kjøpshistorikken uten feil.
- Åpne nettfaner laster ikke lenger seg selv på nytt når en ny versjon publiseres. En nyere versjon venter nå til du godtar oppdateringsbanneret, så en publisering kaster ikke bort det du skriver.
- Nettoppdateringer ugyldiggjør nå hurtigbufrede filer og service workeren, så Firefox og andre nettlesere laster den nye versjonen ved neste besøk.
- Åpne nettfaner oppdager nå en nyere utrullet versjon og tilbyr et oppdateringsfelt på alle skjermer, også på landingssiden og innloggingssidene.
- Handlelister, aktivitet, innsikt, kvitteringsgjennomgang og satsvis utløpsdato kan nå slås av fra Remote Config, og Innstillinger lar deg skjule handlelister, aktivitet og innsikt. Når sporing av utløpsdato er av, skjules også dating av utløp, OCR, tilstanden for varer som snart går ut, og sortering og filtre for utløpsdato. Lagrede datoer forblir synlige i beholdningen. Når beholdning er av, forblir lagrede beholdninger og produkter synlige, og det skjules å legge til, bruke, flytte og redigere dem. Et åpent tilleggsskjema eller en handlelistevelger lukkes også når den modulen slås av. Et åpent utvalg mister også Flytt når beholdning slås av, og å bekrefte eller redigere en dato skriver ingenting etter at sporing av utløpsdato er slått av. Strekkodeskanning skjuler å starte med utløpsdatoen mens sporing av utløpsdato er av, dashbordet skjuler registrerte kvitteringer mens kvitteringsskanning er av, og å lagre en satsvis utløpsdato eller flytte beholdning skriver ingenting hvis den modulen slås av først. En åpen kvitteringsgjennomgang, overføringsvelger eller aktivitetsfeed lukkes også når den modulen slås av, og å bruke beholdning, angre aktivitet eller endre en handleliste skriver ingenting hvis den modulen slås av først. Å importere til en handleliste, flytte beholdning, bruke beholdning fra et åpent antallsark, kaste en oppføring, fullføre et strekkodetillegg eller fullføre en flerskanning skriver heller ingenting hvis den modulen slås av først.
- Nettoppdateringsbanneret bruker ikke lenger statuslinjeinnrykket to ganger, og et nettleservindu i fullskjerm telles ikke lenger som en installert app, så installasjonsvalget forblir synlig på skrivebordet.

## 2026-12-18

- Facebook-knappen ved innlogging og valget for å koble til Facebook i Innstillinger forblir skjult til Facebook-innlogging er slått på.
- Å legge til et produkt lagres nå fortsatt når de utrullede Firestore-reglene henger etter appen, og lagringsfeil vises i det åpne skjemaet i stedet for bak det.
- Handlelister, lager og produkter bruker nå kompakte overskrifter, så tittelen og de samme kontrollene tar mindre plass på telefon og i brede vinduer.
- Hurtighandlinger på dashbordet følger nå handlingene du lar stå på under Innstillinger, Funksjonalitet. Importer vises alltid.
- Dashbordet viser nå «Bruk disse snart» først for varer i utløpsvinduet ditt, de som går ut først øverst, og setter ikke handlelisteforslag først på den stien. Listen er skjult når ingenting er i vinduet, og den legger aldri disse varene på en handleliste.
- Android-testbygg logger nå inn som gjest mot testbackend ved hjelp av et registrert App Check-feilsøkingstoken.

## 2026-12-17

- Produktregisteret bruker nå konsekvent «katalog» (inkludert gjennomgangsseksjonen i Innstillinger). Gamle `/settings/catalogue-review`-lenker åpner fortsatt gjennomgangskøen.
- Lagerlister viser ikke lenger varer dobbelt og lekker ikke beholdning uten plassering inn i et bestemt lager.
- Å fjerne en utløpsdato, flytte en oppføring til et annet lager og slette en oppføring fra detaljvisningen fungerer nå som forventet og går tilbake til forrige visning etter sletting.
- Eksport av data til JSON serialiserer nå tidsstempler uten feil, innlogging med feil påloggingsinformasjon eller for mange forsøk viser tydelige feilmeldinger, frakoblet strekkodeskanning med bekreftet dato teller ikke lenger beholdning dobbelt, og direkte strekkodeskanning på nett tilbyr nå flerskanning.

## 2026-12-16

- Når du markerer en vare som brukt eller kastet, tas det nå fra partiet som utløper først (og deretter udatert beholdning), og varer med null i beholdning forblir synlige som utsolgt etter oppdatering.
- Å slette et produkt, slette et lager med varene i det, masseslette varer (med Angre) og angre en importert kvittering holder nå beholdningen oppdatert, så slettede varer ikke dukker opp igjen.
- Å bruke, kaste, angre eller legge til en utløpsdato på et produkt oppdaterer nå beholdningen direkte, også for varer som bare finnes i beholdningen.
- Å legge til produkter i et lager, flytte kjøpte varer fra en handleliste og gå gjennom anslåtte datoer leser og lagrer nå direkte via katalogen og beholdningen, og snarveien for nesten tomt lager skjules når lageret har flere enn tre varer.
- Redigering av utløpsdato på et beholdningsparti tilbyr nå kameraskanning av utløpsdato sammen med kalendervelgeren på enheter som støtter det.
- Direkte lenker til produkter, kvitteringer, kjøpshistorikk, matsvinn, aktivitet, lagre og handlelister på nett holder nå lasteskjermen oppe til siden har lastet første gang.
- Legg til-knappen for beholdere på oversikten viser nå fremdrift mens en beholder opprettes, innsiktsfliser for utløper snart og utløpt åpner sortert etter tidligste utløpsdato, og antallsknappene på handlelister har tilgjengelige verktøytips.

## 2026-12-12

- Å opprette en konto fra en gjesteøkt fullfører nå registreringen, eller viser en feil du kan prøve på nytt, i stedet for å bli stående på registreringsskjermen.
- Å datere beholdning fra produktskjemaet eller oversikten lagrer enhetene som beholdningspartier. Katalogoppføringen beholder navn og strekkode, og oversikten snakker om beholdning du har, ikke utløp på produktet.
- Å åpne vilkårene eller personvernerklæringen fra en lenke lar den bli stående åpen, i stedet for at du havner på oversikten.
- På et bredt vindu heter språkknappen Bytt språk, og en brødsmule som går tilbake til en seksjon heter Tilbake til den seksjonen.

## 2026-12-10

- Knapper for lister og visninger samles nå på én kant. Under Innstillinger og Funksjonalitet kan du la dem ligge etter innholdet, eller flytte dem til før innholdet.
- Lagerlisten og oversikten viser enhetene som ligger i beholdningen, også et produkt du nettopp skannet. Når du sletter noe, forsvinner det fra listen med en gang, og å slette det igjen gir ikke en feil.
- Å registrere eller skanne et produkt lagrer det i katalogen din og legger enhetene i beholdningen, også en dato som er lest fra koden.
- Når du kobler en strekkode til en kvitteringslinje, blir resterende enheter stående åpne, og å bekrefte en anslått dato lukker ikke linjen før du matcher den. Du kan velge en kvitteringslinje utenom de tre forslagene.
- Du kan foreslå et privat produkt til det globale registeret (en administrator går gjennom det før det publiseres) eller åpne Open Food Facts for å sende det inn der selv.
- Hurtighandlinger ligger nå øverst på oversikten, så de vises på første skjerm på telefoner.
- Nettversjonen setter seg sjeldnere fast på en blank skjerm etter et tidligere besøk, fordi den venter til første skjerm er tegnet før den slår på frakoblet mellomlagring.
- Utløpsdatoer viser nå bare datoen, uten den overflødige «Anslått:»-etiketten.
- Å holde pekeren over kategori- og beholderfilterne viser ikke lenger et verktøytips som gjentar deres egen tekst.
- Kortvisning-knappen på lagersiden ligger nå på samme linje som sorteringskontrollen i toppfeltet, i stedet for å flyte alene på egen linje.
- På et bredt vindu viser oversikten lager og handleliste ved siden av hverandre, og Legg til produkt ligger ved lageret. Antallet varer med anslått dato ligger nå inne i Innsikt.
- Innstillinger er nå det ene stedet for profilen din, hvordan appen fungerer, og import og eksport. På et bredt vindu ligger språk, tema og utlogging på oppgavelinjen.
- Kjøpshistorikk viser hva du har kjøpt fra en skannet kvittering, og den foreslår ikke hva du skal kjøpe neste gang.

## 2026-12-08

- Knappene Ny Handleliste og Nytt lager på oversikten og legg til-knappen på handleliste- og lagersidene viser nå at de jobber mens noe opprettes.
- Når du fjerner alle kvitteringslinjene som holdes tilbake for gjennomgang, spør ikke en ny skanning av samme kvittering igjen, og to trykk på lagre legger ikke lenger til en kvittering to ganger.
- På nett blir lasteskjermen nå stående til appen er ferdig lastet, i stedet for å vise en ny lasteskjerm underveis. Funksjonsbrytere henter seg også inn igjen etter et kort nettverksbrudd ved oppstart.

## 2026-12-07

- Skannede kvitteringer legger til antallet som står først på en linje, for eksempel 2 STK eller 2x, når kvitteringen ikke viser et eget antall; et produktnavn som starter med et tall, som 7 UP, leses ikke lenger som et antall.
- Kvitterings- og butikkjøpslinjer som holdes tilbake for gjennomgang, kan legges til senere uten at de andre linjene legges til på nytt.
- Skannede produkter får en anslått best før-dato ut fra navnet når Open Food Facts ikke oppgir en kategori.
- Du kan nå skjule funksjoner du ikke bruker, som strekkode- eller kvitteringsskanning, i Innstillinger.
- Å bytte fane i navigasjonslinjen åpner nå hver seksjon på startsiden i stedet for å gjenopprette en gammel underside.
- Rettet en feil på nett som kunne oppstå når du lukket vilkårene eller personvernerklæringen mens oversikten åpnet seg.
- Flere trykk på en opprett-knapp mens den fortsatt jobber lager nå én handleliste, ett lager eller ett produkt i stedet for flere; knappen viser at den jobber.
- Du velger nå selv om skannede kvitteringslinjer som ikke tydelig samsvarer med produktene dine, skal legges til, i stedet for at de går rett inn i beholdningen.

## 2026-12-05

- Start registreringen fra velkomstkortet. Skann like pakker rett etter hverandre og behold de ulike utløpsdatoene.
- Anslåtte utløpsdatoer bruker tidligere bekreftede datoer også etter at siste vare er brukt, og teller kalenderdager når klokken stilles.

## 2026-12-04

- Bekreft anslåtte datoer, koble skannede varer til kvitteringen, eller registrer flere produkter i samme kameraøkt.

- Skann en GS1-kode for å fylle inn produkt og utløpsdato samtidig. Når datoen er uleselig, kan du anslå den ut fra tidligere registreringer eller vanlig holdbarhet.

## 2026-12-03
- Sletting av flere varer samtidig er mer pålitelig og viser hvor mange som ble slettet, og aktivitetssiden tilbyr ikke lenger å angre handlinger for mat fra en angret kvittering.
- Hold inne (eller høyreklikk) en vare og velg Velg for å flytte eller slette flere samtidig, med angremulighet.
- Hold inne (eller høyreklikk) en legg til-knapp for å velge hvordan du registrerer varer, og et samlingskort for å åpne det eller legge til uten å åpne.
- Ryddigere lister: filtrene ligger under søkefeltet, sorteringen vises i overskriften, oversikten utelater nulltall, en tom handleliste tar én linje, og legg til-knappen for lagre og lister er lettere.
- Se på oversikten hva du har brukt og kastet de siste 30 dagene, hvordan det utvikler seg og hva du kaster mest, med en visning uke for uke.
- Ny aktivitetsside på dashbordet: se kvitteringer som er lagt til og mat som er brukt eller kastet, og angre.

## 2026-12-02
- Marker mat som «Brukt» eller «Kastet» fra et produkt, produktkortet (sveip eller hold inne) eller oversikten, med angre.
- Kryss av varer på en handleliste og trykk Ferdig å handle for å flytte dem til standardlageret med anslåtte utløpsdatoer, eller la dem flyttes så snart du krysser dem av. Sveip en vare for å fjerne den, med angreknapp.
- Legg til-knapper i tekstfelt, og lagre- og fortsett-knappene for navnebytte, e-postbytte og tilgangskode, er av til du har skrevet noe.
- Bokser, kort og dialoger deler nå noen få standardstørrelser.

## 2026-11-29
- Rettet: når innlogging mislykkes, ser du nå hvorfor og kan prøve igjen, også som gjest.
- Lenker til sider som ikke finnes, sier nå fra og tar deg til startsiden. Når du ikke er logget inn, åpnes siden i appen etter at du har logget inn.
- Rettet: en lenke til personvernerklæringen eller vilkårene viser dem nå over velkomstsiden eller oversikten.
- Nå kan du skanne kvitteringer i nettappen: ta et bilde, sjekk varene og legg dem til.
- Teller du ned en vare på handlelisten til null, fjernes den, og du kan angre.
- Legg til-knappen på sidene for lager og handlelister er tilbake nede til høyre.
- Innsikt på oversikten tar mindre plass.
- Rettet: siden hopper ikke lenger mens en endring lagres.
- Skriv hva som helst på en handleliste som fritekst, uten å opprette et produkt. Hurtigimport gjør det samme.
- Rettet: når du åpner en liste fra oversikten, velges riktig fane, og listesider på mobil har tilbakeknapp og seksjonsnavn.
- Installasjonsbanneret på velkomstsiden vises helt på mobil, festet nederst på skjermen.

## 2026-11-28
- FoodSavr heter nå LettMat, med ny logo, lasteskjerm og velkomstside.
- Du kan prøve appen som gjest fra velkomstsiden.
- Oversikten er nå startskjermen, med snarveier til vanlige oppgaver.
- Handlelister har fått butikkvisning, kjøpshistorikk og hurtigvalg for varer.
- Legg til produkter ved å skanne strekkoden eller utløpsdatoen først.
- Velg vanlige matvarer fra en liste over basisvarer, og importer varer raskt til en handleliste.
- Produkter har fått ikoner.
- Innstillingene har fått nytt design, og du kan eksportere dataene dine som CSV eller JSON.
- Nye kontoer starter tomme, med snarveier for å lage de første listene.
- Større skjermer har fått bedre luft og kontroller for datamaskin.
- Personvernerklæringen, vilkårene og sletting av konto åpnes i egne vinduer.
- Du kan lukke bannere, også det for å installere appen.
- Rettet: du kan gi kameratilgang på nytt etter avslag, og avbryte et innloggingsvindu som henger.
- Oversikten viser produktene dine, utløpsdatoer, handlelister og kvitteringer.
- Registrer flere utløpsdatoer i én omgang, eller legg til en fra et produkt.
- Se en liste over de registrerte kvitteringene dine.
- Dine egne produkter er nå skilt fra produktregisteret.
- Nye beholdninger og handlelister opprettes med en gang. Klikk på et navn for å endre det.
- Profil og innstillinger er nå delt. Utlogging og tilkoblede innloggingskontoer ligger i profilen.
- På brede skjermer erstatter en sti øverst tilbakeknappene.
- Skann strekkoder i nettappen, med hjelp hvis kameratilgang er blokkert.
- Installasjonsveiledningen er nå tilpasset nettleseren din, også Firefox.
- Denne listen viser hva som er nytt. Du finner den i innstillingene.

## 2026-11-26
- Endringer du gjør uten nett lagres og synkroniseres når du er tilkoblet igjen. Nettverksfeil forklares tydeligere.
- Appen starter på språket til enheten din.
- Skjermlesere kan nå lese opp knapper som bare har et ikon.

## 2026-11-25
- Når du sletter en samling, beholdes produkter som også ligger i andre samlinger.
- Du kan koble fra butikkontoer, og hver LettMat-konto har sine egne tilkoblinger.
- Rettet: innstillingene viser riktig tema og appversjon.

## 2026-11-24
- Oversikten viser utgåtte varer over dem som snart går ut.
- Når du legger til et produkt manuelt, foreslås en utløpsdato.
- Uten kamera kan du skrive inn strekkoder.

## 2026-11-23
- Brede skjermer har fått ny layout.
- Rettet: Facebook-innlogging viser en feilmelding når den mislykkes.

## 2026-11-22
- Søk, sorter og filtrer produktene dine.
- Innstillingene dine følger kontoen på tvers av enheter.
- Du kan slette kontoen din.
- Skanning av utløpsdato forstår norsk merking og datoer med bare måned og år.
- Varer fra skannede kvitteringer legges i beholdningen med anslått utløpsdato, uten duplikater om du skanner på nytt.
- Rettet: produkter med ukjent strekkode kan lagres.

## 2026-11-21
- Du kan installere nettappen på enheten din.
- Rettet: Google- og Facebook-innlogging virker på nett og Android.

## 2026-10-07
- Skann kvitteringer og utløpsdatoer med kameraet.
- Tilbakestill glemt passord eller endre e-postadressen din.
- Les personvernerklæringen og vilkårene i appen.

## 2026-04-28
- Dra ned for å oppdatere lister.

## 2026-03-09
- Utløpsdato kan anslås ut fra produktkategorien.

## 2026-03-01
- Finn frem med den nye navigasjonslinjen nederst, og opprett, rediger og slett innholdet ditt.

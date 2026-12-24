// Glubschi – Alle Sprüche der Augen

import AppKit
import SwiftUI
import ServiceManagement
import NaturalLanguage   // Wortarten (Nomen, Verb …) für die Großschreibung
import IOKit.ps
import UniformTypeIdentifiers   // „Andere App …“: nur Programme auswählbar
import CryptoKit          // Prüfsumme heruntergeladener Modelle
import Carbon.HIToolbox   // IsSecureEventInputEnabled: erkennt Passwort-Eingaben
#if canImport(FoundationModels)
import FoundationModels    // Apples Sprachmodell auf dem Mac (macOS 26+, Apple Intelligence)
#endif

enum Lines {
    static let hello = ["Hallo?", "Huhu?", "Hallo-o?", "Klopf, klopf?"]
    static let anyoneThere = ["Ist da noch jemand?", "Bist du noch da?", "Ich seh dich gar nicht mehr …", "Hast du mich vergessen? 🥺"]
    static let fallingAsleep = ["Na gut … ich mach kurz die Augen zu.", "Dann mach ich eben ein Nickerchen.",
                                "*gähn* … nur fünf Minuten …", "Ich ruh mich mal kurz aus …"]
    static let wokeUp = ["Huch! Ich war gar nicht weg!", "Oh, da bist du ja wieder!",
                         "Ich hab nur kurz die Augen ausgeruht …", "Bin wach! Bin wach!", "Hä? Wo? Was? Ach, du!"]
    static let backEarly = ["Ah, doch noch da! 😊", "Puh, da bist du ja.", "Ach, du bist es!", "Ich dachte schon …"]
    static let dizzy = ["Mir ist sooo schwindelig …", "Hör auf! Alles dreht sich!", "Uiuiui …", "Nochmal! … Nein, lieber nicht."]
    static let poked = ["Aua!", "Hey! 😠", "Nicht pieksen!", "Hihi, das kitzelt!", "Ins Auge? Echt jetzt?"]
    static let fast = ["Woah, langsam!", "Huiii!", "Wo willst du denn so schnell hin?"]
    static let yawn = ["*gähn*", "Schon ganz schön spät …", "Wollen wir nicht langsam Feierabend machen?",
                       "Meine Augen werden so schwer …"]
    static let mail = ["Oh, Post! 📬", "Da will was von dir!", "Pling!", "Guck mal, da oben!"]
    static let morning = ["Guten Morgen! ☀️", "Moin! Schon Kaffee gehabt? ☕️", "Morgen! Auf geht's!"]
    static let searching = ["Boah, wo ist der bloß …", "Mauszeiger? Huhu?", "Wo hat der sich denn versteckt?",
                            "Hat jemand meinen Mauszeiger gesehen?"]
    static let found = ["Ah, da ist er ja!", "Gefunden! 🎉", "Da bist du ja, kleiner Pfeil!"]
    static let chaseStart = ["Warte auf mich!", "Hinterher!", "Hab dich gleich!", "Nicht so schnell!",
                             "Komm schon!", "Lauf nur, ich krieg dich!", "Achtung, fertig, los!"]
    static let bump = ["Autsch!", "Hey, pass doch auf!", "Platz da!", "Du stehst mir im Weg!", "Ey!", "Vorsicht, Kurve!", "Rempel nicht!"]
    static let caught = ["Hab dich! 😄", "Erwischt!", "Tschakka!", "Da bist du ja!", "Ätsch, zu langsam!"]
    // Nach dem Wischen auf einen anderen Schreibtisch
    static let spaceSwitch = ["Wusch!", "Da bin ich!", "Wo willst du hin?!", "Komm schon …", "Warte doch!",
                              "Nicht ohne mich!", "Schwupps – hinterher!", "Hey, nicht einfach umziehen!"]
    static let together = ["Synchron! 🙌", "Zusammen sind wir schneller!", "Perfekt im Takt!", "Doppelt hält besser!"]
    static let slip = ["Uuuups!", "Bremse kaputt!", "Huiii – zu viel Schwung!", "Glatteis!", "Wer hat hier gewischt?!"]
    static let missing = ["Hier fehlt doch was …", "Moment … wo ist der andere?", "Hallo? Kollege?", "Äh … ich bin allein hier."]
    static let lateArrival = ["Sorry, verlaufen! 😅", "Bin ja schon da!", "Hab ich was verpasst?", "Musste noch kurz was erledigen."]
    static let chaseEnd = ["Puh, außer Atem …", "Ich flieg mal wieder heim.", "Genug gejagt."]
    static let typing = ["Was schreibst du da? 👀", "Ich schau dir beim Tippen zu!", "Tipp, tipp, tipp …"]
    static let meow = ["Miau!", "Miu? 🐾", "Mrrrau.", "Miau, miau!", "Mau.", "Prrr … 🐾"]
    static let purr = ["Prrr … prrr … 💤", "Schnurr … 💤"]
    static let meowTail = ["Miau!", "Miu~", "Mrrau.", "🐾", "Miau 🐾"]
    static let ladyTail = ["💋", "✨", "😘", "💅"]
    static let privacy = ["Ich guck weg! 🙈", "Passwort? Ich seh nix!", "Augen zu, versprochen! 🙈"]
    static let pause = ["Pause!"]
    static let caps = ["WARUM SCHREIEN WIR?", "HUCH! SO LAUT?", "Psst … Feststelltaste! 🙉", "AUA, MEINE OHREN! Äh … Augen."]
    static let erasing = ["Puh, schwere Geburt?", "Der Radiergummi glüht schon! 🔥", "Weg damit, weg damit …",
                          "Nochmal von vorn? Ich hab nichts gesehen. 👀"]
    static let called = ["Ja? Hast du mich gerufen? 👀", "Hier! Ich bin da!", "Wer stört? Ach, du! 😄", "Glubschi zu Diensten! 👀"]
    static let loved = ["Och, gern! 🥰", "Hach … 😍", "Du bist aber nett! 💕"]
    static let bright = ["Boah, ist das hell hier! 😎", "Sonne? Ich bin vorbereitet. 😎", "Helligkeit auf Anschlag? Brille auf! 😎",
                         "Meine Augen! … Ah, besser. 😎"]
    static let hiccupStart = ["Oh nein … Hicks! Schluckauf!", "Hicks! Oh oh …", "Ich glaub, ich hab … Hicks!"]
    static let hiccup = ["Hicks!", "Hicks! 😳", "*hicks*", "Hi… Hicks!", "Hicks! Entschuldigung."]
    static let hiccupCured = ["Huch! … Oh, er ist weg! Danke! 😊", "Hui! Erschreckt – und weg ist er!", "Danke, das hat geholfen!"]
    static let hiccupOver = ["Puh, vorbei.", "Endlich, der Schluckauf ist weg."]
    static let christmasEve = ["Frohe Weihnachten! 🎄", "Fröhliche Weihnachten! 🎁", "Heute ist Heiligabend! 🎄✨"]
    static let advent = ["Schon in Weihnachtsstimmung! 🎄", "Bald ist Weihnachten! 🎁", "Draußen kalt, hier gemütlich. ☕️"]
    static let newYearCountdown = ["Gleich ist es so weit! 10 … 9 … 8 … 🎆", "Countdown läuft! 🎆"]
    static let newYear = ["Frohes neues Jahr! 🎆", "Prosit Neujahr! 🥂", "Willkommen im neuen Jahr! 🎆✨"]
    static let easter = ["Frohe Ostern! 🐣", "Ich hab ein Ei gefunden! 🥚", "Hoppel, hoppel … Frohe Ostern! 🐰"]
    static let easterEgg = ["Da! Noch ein Ei! 🥚", "Ich glaub, hinterm Dock liegt ein Ei … 🥚"]
    static let halloween = ["Buh! 🎃", "Süßes oder Saures? 🍬", "Huuuh … gruselig heute! 👻"]
    static let workEnd60 = ["Noch eine Stunde bis Feierabend! 💪", "Endspurt: 60 Minuten!"]
    static let workEnd30 = ["Noch 30 Minuten! 💪", "Halbe Stunde noch – das schaffst du!"]
    static let workEnd15 = ["Noch 15 Minuten. Schon mal aufräumen? 🧹", "Viertelstunde! Gleich geschafft."]
    static let workEnd5 = ["5 Minuten! Jacke schon in Reichweite? 🧥", "Nur noch 5 Minuten!"]
    static let workEndNow = ["FEIERABEND! 🎉", "Geschafft! Ab nach Hause! 🏠", "Feierabend! Rechner aus, Füße hoch! 🛋️"]
    static let fashion = ["Modenschau! ✨", "Mal was anderes anprobieren …", "Wie steht mir das? 💃", "Zeit für ein neues Outfit!"]
    static let fashionEnd = ["Und zurück zu mir. 😌", "Am Ende bin ich doch am schönsten so.", "Das war's – Vorhang zu!"]
    static let shades = ["Zu hell hier. 😎", "Mittagssonne … 😎", "Sonnenbrille auf! 😎", "Cool bleiben. 😎"]
    static let afterPause = ["Mahlzeit! 🍝", "So, weiter geht's!", "Herrlich, das tat gut."]
    static let hudOnline = ["Systeme bereit.", "Alle Systeme online.", "Initialisierung abgeschlossen."]
    static let pluggedIn = ["Yeah, volle Power! ⚡️", "Strom! Jetzt geht's rund! ⚡️", "Juhu, Saft! Volle Leistung! 🔌",
                            "Turbo an! 🚀"]
    static let unplugged = ["Akku-Modus – ich mach mal etwas langsamer. 🔋", "Okay, ich schalte einen Gang runter.",
                            "Strom weg? Dann wird gespart."]

    /// Im HUD-Stil klingen die Augen wie ein Bordcomputer.
    /// Sprüche mit Namen – „%@“ wird durch den hinterlegten Namen ersetzt.
    static func personal(_ lines: [String]) -> [String]? {
        guard let first = lines.first else { return nil }
        let style = Prefs.shared.style
        if style != .hud, let own = table(for: style), own[first] != nil { return nil }   // eigene Stimme statt der Standard-Sprüche
        let table = style == .hud ? namedHUD : named
        return table[first]
    }
    private static let named: [String: [String]] = [
        hello[0]: ["%@? Hallo?", "Huhu, %@?", "%@-ii? Bist du da?"],
        anyoneThere[0]: ["%@, bist du noch da?", "Hast du mich vergessen, %@? 🥺", "%@? Ich seh dich gar nicht mehr …"],
        fallingAsleep[0]: ["Gute Nacht, %@ … 💤", "Weck mich, wenn du wieder da bist, %@."],
        wokeUp[0]: ["Oh, %@! Da bist du ja wieder!", "Huch, %@! Ich war gar nicht weg!"],
        backEarly[0]: ["Ah, %@! Doch noch da! 😊", "Puh, %@, da bist du ja."],
        dizzy[0]: ["%@, mir ist schwindelig!", "Hör auf, %@! Alles dreht sich!"],
        poked[0]: ["Aua, %@!", "Hey, %@! 😠", "Hihi, %@, das kitzelt!"],
        mail[0]: ["Post für %@! 📬", "%@, da will was von dir!"],
        morning[0]: ["Guten Morgen, %@! ☀️", "Moin %@! Schon Kaffee gehabt? ☕️"],
        evening[0]: ["Schönen Feierabend, %@! 🌇", "Na %@, schon Feierabend?"],
        night[0]: ["%@, du bist ja noch wach! 🦉", "So spät noch am Rechner, %@?"],
        searching[0]: ["%@, wo ist denn dein Mauszeiger?", "Boah, %@, wo ist der bloß …"],
        found[0]: ["Da ist er ja, %@!", "Gefunden, %@! 🎉"],
        caught[0]: ["Hab dich, %@! 😄", "Erwischt, %@!"],
        spaceSwitch[0]: ["Wo willst du hin, %@?!", "Warte, %@!", "Komm schon, %@ …", "Nicht ohne mich, %@!"],
        missing[0]: ["%@, hier fehlt doch was …", "%@, hast du den anderen gesehen?"],
        lateArrival[0]: ["Sorry, %@ – verlaufen! 😅", "Bin ja schon da, %@!"],
        typing[0]: ["Was schreibst du da, %@? 👀", "Ich schau dir beim Tippen zu, %@!"],
        privacy[0]: ["Keine Sorge, %@, ich guck weg! 🙈", "Dein Passwort ist sicher, %@! 🙈"],
        afterPause[0]: ["Mahlzeit, %@! 🍝", "So %@, weiter geht's!"],
        pluggedIn[0]: ["Danke für den Strom, %@! ⚡️", "Yeah %@, volle Power! ⚡️"],
        meow[0]: ["Miau, %@!", "%@? Miu? 🐾"],
    ]
    private static let namedHUD: [String: [String]] = [
        hello[0]: ["%@? Bitte melden.", "Ping an %@ …"],
        anyoneThere[0]: ["Suche nach %@ …", "Keine Spur von %@."],
        wokeUp[0]: ["Willkommen zurück, %@.", "%@ erkannt. Systeme online."],
        backEarly[0]: ["%@ erkannt. Willkommen zurück."],
        morning[0]: ["Guten Morgen, %@. Systeme bereit."],
        night[0]: ["%@, es ist spät. Empfehle Ruhemodus."],
        typing[0]: ["Eingabe von %@ wird verfolgt."],
        privacy[0]: ["Passworteingabe von %@ erkannt. Sensoren aus."],
        hudOnline[0]: ["Alle Systeme online. Zu Diensten, %@.", "Willkommen, %@."],
        spaceSwitch[0]: ["Folge %@ in neuen Sektor."],
        pluggedIn[0]: ["Externe Energie bestätigt, %@. Volle Leistung."],
    ]

    /// Gedankenblase bei einem Tippfehler: {w} = falsch geschriebenes Wort, {r} = richtig, {n} = Name
    static func spelling(wrong: String, right: String) -> String {
        let plain = ["Psst … „{r}“, nicht „{w}“! 🤓", "„{w}“? Du meinst wohl „{r}“ 😏", "*hust* … {r} … *hust* 🤭",
                     "Ich sag ja nix … aber: {r} ✍️", "„{w}“? Ernsthaft? „{r}“! 🙄", "Mein Auge sagt: {r} 👀",
                     "Fast! Aber „{r}“ 😌", "Uiui, „{w}“ … {r} wär richtig 🧐"]
        let named = ["{n}, {n} … „{r}“ und nicht „{w}“!! 🙄", "Ach {n} … das heißt „{r}“ 😅",
                     "Na, {n}? „{r}“ schreibt man anders als „{w}“ 😏"]
        let pool: [String]
        switch Prefs.shared.style {
        case .hud:   pool = ["Korrektur: „{r}“ statt „{w}“.", "Orthografie-Abweichung: {w} → {r}", "Eingabefehler erkannt. Vorschlag: {r}"]
        case .cat:   pool = ["Miau! „{r}“, nicht „{w}“ 😼", "Ts, ts … {r}. Miau.", "*schnurr* … {r} wär richtig 🐾"]
        case .robot: pool = ["BEEP. {w} → {r}.", "FEHLER 404: „{w}“. Meinten Sie „{r}“?", "Rechtschreibmodul: {r} 🤖"]
        case .love:  pool = ["Aww, fast! „{r}“ 💕", "Ich mag dich trotzdem … aber „{r}“ 💘"]
        case .lady:  pool = ["Schätzchen, das heißt „{r}“ 💅", "Ach Liebes … „{r}“, nicht „{w}“ 💋", "Na, Schätzchen? „{r}“ ✨"]
        case .alien: pool = ["Erdlingssprache ist schwer: „{r}“ 👽", "Mein Übersetzer sagt: {r}", "„{w}“? Auf meinem Planeten heißt das „{r}“."]
        case .grumpy: pool = ["„{r}“. Ist das so schwer?", "Ts. {r}. Nicht „{w}“.", "Schon wieder. „{r}“! 😤"]
        case .octopus: pool = ["Blubb! „{r}“, nicht „{w}“ 🐙", "Acht Arme und trotzdem: {r}!", "Kleiner Tintenklecks? {r} 🫧"]
        case .grandpa: pool = ["Zu meiner Zeit schrieb man „{r}“!", "Mein Junge … das heißt „{r}“. 👴", "„{w}“? Was lernt ihr heute in der Schule? {r}!"]
        case .reindeer: pool = ["Muuh … äh, ich meine: „{r}“! 🦌", "Meine Nase leuchtet rot – wie dein „{w}“. Richtig: {r}", "Ho ho … das heißt „{r}“! 🎄"]
        case .astronaut: pool = ["Bodenkontrolle meldet: „{r}“ statt „{w}“ 🚀", "Funkspruch korrigiert: {r}", "Kurskorrektur: {w} → {r}"]
        case .pixel: pool = ["SYNTAX ERROR: {w} → {r}", "-10 PUNKTE! RICHTIG: {r}", "TIPPFEHLER! RETRY: {r} 👾"]
        default:
            let name = Prefs.shared.userName
            pool = !name.isEmpty && Double.random(in: 0...1) < 0.5 ? named : plain
        }
        return (pool.randomElement() ?? "{r}")
            .replacingOccurrences(of: "{w}", with: BubbleView.markWrong + wrong + BubbleView.markEnd)
            .replacingOccurrences(of: "{r}", with: BubbleView.markRight + right + BubbleView.markEnd)
            .replacingOccurrences(of: "{n}", with: Prefs.shared.userName)
    }

    static func styled(_ lines: [String]) -> [String] {
        guard let first = lines.first, let table = table(for: Prefs.shared.style) else { return lines }
        return table[first] ?? lines
    }
    private static func table(for style: EyeStyle) -> [String: [String]]? {
        switch style {
        case .hud: return hud
        case .alien: return alien
        case .grumpy: return grumpy
        case .octopus: return octopus
        case .grandpa: return grandpa
        case .pixel: return pixel
        case .astronaut: return astronaut
        case .reindeer: return reindeer
        default: return nil
        }
    }
    /// Begrüßung beim Umschalten auf einen Stil
    static func intro(for style: EyeStyle) -> [String]? {
        switch style {
        case .hud: return hudOnline
        case .alien: return ["Bringt mich zu eurem Cursor. 👽", "Landung geglückt. Hallo, Erdling!", "Drei Augen sehen mehr als zwei."]
        case .grumpy: return ["Was willst du?", "Ja, ja. Ich bin wach. Leider.", "Na toll. Schon wieder ich."]
        case .octopus: return ["Blubb! Acht Arme, zwei Augen. 🐙", "Hallo aus der Tiefsee!", "Blubb blubb – bereit!"]
        case .grandpa: return ["Wo ist meine Brille? … Ach, auf der Nase. 👴", "Na, mein Junge?", "Ich bin ja schon da, nicht so hetzen."]
        case .pixel: return ["PLAYER 1 READY 👾", "LEVEL START!", "8 BIT, 100 % GLUBSCH"]
        case .reindeer: return ["Hufe poliert, Nase leuchtet – los geht's! 🦌", "Ich zieh heute keinen Schlitten, ich schau dir zu. 🎄", "Frohe Weihnachtszeit! Die Nase ist an. 🔴"]
        case .astronaut: return ["Helm zu, Sauerstoff an – los geht's! 🚀", "Bodenkontrolle, ich sehe den Cursor.", "Countdown läuft: 3 … 2 … 1 … Glubsch!"]
        default: return nil
        }
    }
    private static let alien: [String: [String]] = [
        hello[0]: ["Erdling? Bitte kommen.", "Hallo? Ist das hier die Erde?"],
        anyoneThere[0]: ["Signal zum Erdling verloren …", "Kein Erdling in Sichtweite."],
        fallingAsleep[0]: ["Ich geh in den Kälteschlaf … 💤", "Rückflug zum Mutterschiff … 💤"],
        wokeUp[0]: ["Huch! Bin ich noch auf der Erde?", "Kälteschlaf beendet!"],
        backEarly[0]: ["Ah, der Erdling ist zurück!", "Erdling wieder geortet. 👽"],
        poked[0]: ["Hey! Bei uns ist das eine Kriegserklärung!", "Nicht das mittlere Auge!", "Aua … auf drei Augen gleichzeitig?"],
        dizzy[0]: ["Schlimmer als ein Wurmloch!", "Alle drei Augen drehen sich!"],
        morning[0]: ["Guten Morgen, Erdling! ☀️", "Eure Sonne ist schon wieder da."],
        evening[0]: ["Feierabend? So was haben wir auf meinem Planeten nicht."],
        night[0]: ["Auf meinem Planeten ist jetzt Mittag. Und bei dir?"],
        typing[0]: ["Interessante Erdlingszeichen …", "Ich beobachte deine Schrift. Für die Wissenschaft. 👽"],
        searching[0]: ["Wo ist der kleine Pfeil hin? Entführt?", "Zeiger vom Radar verschwunden!"],
        found[0]: ["Zeiger gesichtet! 🛸", "Da ist er ja, der kleine Pfeil!"],
        caught[0]: ["Gefangen! Ab ins Raumschiff! 🛸", "Erwischt, Erdlingspfeil!"],
        mail[0]: ["Eine Botschaft! Von Erdlingen?", "Nachricht empfangen. 📡"],
    ]
    private static let grumpy: [String: [String]] = [
        hello[0]: ["Hallo? Na super.", "Ist ja niemand da. Typisch."],
        anyoneThere[0]: ["Mir egal, ob du da bist.", "Gut. Ruhe endlich."],
        fallingAsleep[0]: ["Ich schlaf jetzt. Stör nicht.", "Weck mich bloß nicht. 💤"],
        wokeUp[0]: ["Was?! Ich hab grad so schön geschlafen!", "Muss das sein?"],
        backEarly[0]: ["Schon wieder da? Hmpf.", "Ach, du."],
        poked[0]: ["Lass das!", "Noch einmal und ich zwinker nicht mehr!", "Finger weg!"],
        dizzy[0]: ["Hör auf! Mir wird schlecht!", "Sehr witzig. Wirklich."],
        morning[0]: ["Morgen. Leider.", "Schon wieder Montag? Fühlt sich so an.", "Kein Kaffee, keine Laune."],
        evening[0]: ["Endlich Feierabend.", "Na, wurde auch Zeit."],
        night[0]: ["Geh ins Bett. Ich will schlafen.", "Es ist mitten in der Nacht!"],
        typing[0]: ["Schreib halt.", "Tipp, tipp. Gähn.", "Das liest doch eh keiner."],
        searching[0]: ["Wo ist der blöde Zeiger?", "Ich such den nicht. … Na gut."],
        found[0]: ["Da. Zufrieden?", "Gefunden. Juhu. Nicht."],
        caught[0]: ["Hab dich. Kann ich jetzt wieder schlafen?", "Erwischt. Ganz toll."],
        mail[0]: ["Schon wieder eine Nachricht.", "Post. Bestimmt Werbung."],
    ]
    private static let octopus: [String: [String]] = [
        hello[0]: ["Blubb? Hallo?", "Huhu aus dem Aquarium?"],
        anyoneThere[0]: ["Ist das Wasser hier leer?", "Blubb … niemand da?"],
        fallingAsleep[0]: ["Ich roll mich mal ein. 💤", "Zeit für ein Nickerchen in der Höhle. 💤"],
        wokeUp[0]: ["Blubb! Ich war wach! Ehrlich!", "Huch, Tinte verloren!"],
        backEarly[0]: ["Da bist du ja wieder! 🐙", "Blubb, schön dich zu sehen!"],
        poked[0]: ["Hey, ich spritz gleich Tinte!", "Nicht anfassen, ich werd sonst rot!", "Blubb! Das kitzelt!"],
        dizzy[0]: ["Ich hab mich in meinen Armen verknotet!", "Strudel! Hilfe!"],
        morning[0]: ["Guten Morgen! Ebbe oder Flut? 🌊", "Moin aus der Tiefsee!"],
        evening[0]: ["Feierabend! Ab in die Höhle. 🐙"],
        night[0]: ["In der Tiefsee ist es auch immer dunkel.", "Nachtschwimmer, was?"],
        typing[0]: ["Ich könnte mit acht Armen gleichzeitig tippen!", "Blubb, schön schnell!"],
        searching[0]: ["Wo ist der Zeiger? Im Seetang?", "Ich such mal hinter dem Korallenriff …"],
        found[0]: ["Gefunden! Blubb! 🎉", "Da ist er!"],
        caught[0]: ["Hab dich – mit allen acht Armen!", "Gefangen! 🐙"],
        mail[0]: ["Flaschenpost! 🍾", "Eine Nachricht aus der Strömung!"],
    ]
    private static let grandpa: [String: [String]] = [
        hello[0]: ["Hallo? Ich hör so schlecht.", "Ist da wer? Sprich lauter!"],
        anyoneThere[0]: ["Die jungen Leute haben nie Zeit …", "Wo sind die denn alle hin?"],
        fallingAsleep[0]: ["Ich mach nur kurz die Augen zu … 💤", "Nur ein kleines Nickerchen … 💤"],
        wokeUp[0]: ["Ich hab nicht geschlafen! Ich hab nachgedacht!", "Hm? Was? Wer?"],
        backEarly[0]: ["Ah, da bist du ja, mein Junge!", "Schön, dass du vorbeischaust!"],
        poked[0]: ["Na, na, na! Nicht so stürmisch!", "Vorsicht, meine Brille!", "Früher hätte es dafür was gegeben!"],
        dizzy[0]: ["Oh je, mein Kreislauf!", "Langsam, ich bin nicht mehr der Jüngste!"],
        morning[0]: ["Guten Morgen! Ich bin seit fünf Uhr wach.", "Morgen! Früher sind wir um vier aufgestanden."],
        evening[0]: ["Feierabend? Zu meiner Zeit haben wir bis acht gearbeitet."],
        night[0]: ["So spät noch wach? Das ist nicht gesund!", "Ab ins Bett, es ist schon dunkel!"],
        typing[0]: ["Früher hatten wir keine Tab-Taste!", "Wir haben noch mit der Schreibmaschine geschrieben.", "Nicht so schnell, ich komm nicht mit!"],
        searching[0]: ["Wo ist denn der Zeiger? Ich seh nix ohne Brille.", "Hab ich den verlegt?"],
        found[0]: ["Ah, da ist er ja! Lag die ganze Zeit da.", "Gefunden! Die Augen sind noch gut!"],
        caught[0]: ["Hab dich! Bin noch fit!", "Erwischt! Wer sagt, ich wär langsam?"],
        mail[0]: ["Ein Brief? Hoffentlich von den Enkeln!", "Post! Früher kam die nur einmal am Tag."],
    ]
    private static let reindeer: [String: [String]] = [
        hello[0]: ["Hallo? Ist hier der Nordpol?", "Huhu? Der Schlitten wartet!"],
        anyoneThere[0]: ["Ist noch jemand da? Ich leuchte extra hell!", "Allein im Schnee …"],
        fallingAsleep[0]: ["Ich leg mich ins Heu … 💤", "Nase auf Sparflamme … 💤"],
        wokeUp[0]: ["Huch! Ist schon Heiligabend?", "Bin wach! Wo ist der Schlitten?"],
        backEarly[0]: ["Da bist du ja wieder! 🦌", "Schön, dass du da bist!"],
        poked[0]: ["Nicht an die Nase! Die ist empfindlich!", "Hey, das Geweih ist frisch poliert!", "Autsch! 🦌"],
        dizzy[0]: ["Mir ist schwindlig wie nach drei Runden um den Weihnachtsbaum!", "Zu viel Glühwein? Nein, zu viel Drehen!"],
        morning[0]: ["Guten Morgen! Heute schon Plätzchen gegessen? 🍪", "Morgen! Frischer Schnee draußen? ❄️"],
        evening[0]: ["Feierabend! Zeit für Kakao. ☕️"],
        night[0]: ["Pssst … gleich kommen die Geschenke. 🎁", "Nachtflug? Meine Nase leuchtet den Weg!"],
        typing[0]: ["Schreibst du den Wunschzettel? ✍️", "Ein Brief an den Nordpol?"],
        searching[0]: ["Wo ist der Zeiger? Ich leuchte mal …", "Zeiger im Schneegestöber verloren!"],
        found[0]: ["Da ist er! Meine Nase hat ihn gefunden! 🔴", "Gefunden!"],
        caught[0]: ["Hab dich! Ab in den Schlitten!", "Eingefangen! 🦌"],
        mail[0]: ["Post vom Nordpol? 📬", "Ein Brief! Vielleicht ein Wunschzettel?"],
    ]
    private static let astronaut: [String: [String]] = [
        hello[0]: ["Bodenkontrolle? Bitte kommen.", "Hallo? Funkcheck, eins, zwei …"],
        anyoneThere[0]: ["Funkstille … ist da noch jemand?", "Ich treibe hier allein im All …"],
        fallingAsleep[0]: ["Gehe in den Schlafsack. Schwerelos. 💤", "Bordzeit: Nachtruhe. 💤"],
        wokeUp[0]: ["Huch! Wo bin ich? Ach, im Orbit.", "Wecksignal empfangen!"],
        backEarly[0]: ["Funkkontakt wiederhergestellt!", "Da ist ja die Bodenkontrolle!"],
        poked[0]: ["Nicht an den Helm klopfen!", "Hey, das gibt Kratzer im Visier!", "Druckverlust! … Nein, doch nicht."],
        dizzy[0]: ["Schwerelos ist ja schön, aber DAS?", "Rotation stoppen! Mir wird schlecht!"],
        morning[0]: ["Guten Morgen! Die Sonne geht heute 16-mal auf. ☀️", "Morgen! Erst mal Kaffee aus der Tube."],
        evening[0]: ["Feierabend! Andocken und ausruhen."],
        night[0]: ["Hier oben ist es immer Nacht. Und bei dir?", "Sternenwache, was?"],
        typing[0]: ["Funkspruch wird aufgezeichnet …", "Logbuch-Eintrag läuft!"],
        searching[0]: ["Zeiger außer Sichtweite. Suche im Orbit …", "Wo ist der kleine Pfeil? Abgedriftet?"],
        found[0]: ["Zeiger gesichtet! Kurs halten!", "Ziel erfasst! 🚀"],
        caught[0]: ["Andockmanöver geglückt!", "Eingefangen – wie ein Satellit!"],
        mail[0]: ["Funkspruch von der Erde! 📡", "Neue Nachricht von der Bodenkontrolle!"],
    ]
    private static let pixel: [String: [String]] = [
        hello[0]: ["PRESS START?", "PLAYER 1? HALLO?"],
        anyoneThere[0]: ["INSERT COIN …", "PLAYER 1 HAS LEFT THE GAME?"],
        fallingAsleep[0]: ["GAME PAUSED 💤", "SPEICHERE SPIELSTAND … 💤"],
        wokeUp[0]: ["CONTINUE? JA!", "SPIELSTAND GELADEN!"],
        backEarly[0]: ["PLAYER 1 IST ZURÜCK!", "EXTRA-LEBEN! ⭐️"],
        poked[0]: ["-1 LEBEN!", "AUTSCH! TREFFER!", "HIT! 💥"],
        dizzy[0]: ["GLITCH! GLITCH!", "BILDSCHIRM DREHT SICH!"],
        morning[0]: ["NEUER TAG, NEUES LEVEL! ☀️", "GUTEN MORGEN, PLAYER 1!"],
        evening[0]: ["LEVEL GESCHAFFT! FEIERABEND!", "HIGHSCORE FÜR HEUTE!"],
        night[0]: ["NACHT-LEVEL FREIGESCHALTET 🌙", "NOCH EINE RUNDE?"],
        typing[0]: ["COMBO x10!", "TASTEN-COMBO! 👾", "+100 PUNKTE"],
        searching[0]: ["ZEIGER NICHT GEFUNDEN. ERROR 404.", "WO IST DER SPRITE HIN?"],
        found[0]: ["ITEM GEFUNDEN! 🎉", "+500 PUNKTE!"],
        caught[0]: ["GAME OVER FÜR DEN ZEIGER!", "GETROFFEN! 👾"],
        mail[0]: ["NEUE NACHRICHT! 📬", "QUEST ERHALTEN!"],
    ]
    private static let hud: [String: [String]] = [
        hello[0]: ["Ping … Hallo?", "Benutzer nicht erkannt. Hallo?"],
        anyoneThere[0]: ["Keine Aktivität festgestellt.", "Suche nach Lebenszeichen …"],
        fallingAsleep[0]: ["Energiesparmodus wird aktiviert …", "Fahre Systeme herunter …"],
        wokeUp[0]: ["Systeme wieder online.", "Neustart abgeschlossen. Willkommen zurück."],
        backEarly[0]: ["Benutzer erkannt. Willkommen zurück.", "Präsenz bestätigt."],
        dizzy[0]: ["Warnung: Gyroskop instabil!", "Kalibrierung fehlgeschlagen …"],
        poked[0]: ["Sensorkontakt registriert.", "Bitte die Optik nicht berühren.", "Autsch. Wurde protokolliert."],
        fast[0]: ["Bewegung erkannt!", "Ziel bewegt sich schnell!"],
        yawn[0]: ["Energie des Benutzers niedrig.", "Empfehle Ruhephase."],
        mail[0]: ["Eingehende Nachricht.", "Neue Meldung erkannt."],
        morning[0]: ["Guten Morgen. Alle Systeme bereit.", "Systemstart abgeschlossen. Guten Morgen."],
        evening[0]: ["Tagesprotokoll abgeschlossen. Schönen Feierabend."],
        night[0]: ["Ungewöhnliche Uhrzeit festgestellt.", "Nachtmodus aktiv."],
        searching[0]: ["Mauszeiger … nicht gefunden.", "Scanne Bildschirm nach Zeiger …"],
        found[0]: ["Ziel erfasst.", "Zeiger lokalisiert."],
        chaseStart[0]: ["Ziel wird verfolgt.", "Verfolgung eingeleitet."],
        bump[0]: ["Kollision erkannt.", "Abstand unterschritten!"],
        caught[0]: ["Ziel eingeholt.", "Ziel umstellt."],
        spaceSwitch[0]: ["Sektorwechsel erkannt.", "Folge Benutzer in neuen Sektor.", "Sprung abgeschlossen."],
        together[0]: ["Synchronflug bestätigt.", "Formation gehalten."],
        slip[0]: ["Warnung: Schubkontrolle verloren!", "Trägheitsdämpfer offline!"],
        missing[0]: ["Einheit 2 nicht gefunden. Suche …", "Verband unvollständig."],
        lateArrival[0]: ["Einheit 2 wieder im Verband.", "Nachzügler eingetroffen."],
        chaseEnd[0]: ["Rückkehr zur Basis.", "Verfolgung beendet."],
        typing[0]: ["Texteingabe erkannt.", "Überwache Schreibposition."],
        privacy[0]: ["Passworteingabe erkannt. Sensoren aus.", "Sicherheitsmodus: Optik deaktiviert."],
        afterPause[0]: ["Pause beendet. Systeme bereit.", "Weiter im Protokoll."],
        pluggedIn[0]: ["Externe Energiequelle erkannt. Volle Leistung.", "Energie: maximal. Alle Systeme auf 100 %."],
        unplugged[0]: ["Wechsle auf Akkubetrieb. Leistung gedrosselt.", "Energiesparprotokoll aktiv."],
    ]
    static let evening = ["Schönen Feierabend! 🌇", "Na, schon Feierabend?"]
    static let night = ["Du bist ja noch wach! 🦉", "Nachteule, was? 🌙", "So spät noch am Rechner?"]
}

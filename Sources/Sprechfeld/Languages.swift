import Foundation

/// The languages the user speaks. None chosen means any of them, detected while speaking.
enum Languages {
    static let all = ["ar", "zh", "nl", "en", "fr", "de", "el", "it", "ja", "ko", "pl", "pt", "es", "vi"]
    static func name(_ code: String) -> String { Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code }
    static func sorted(_ codes: Set<String>) -> [String] { codes.filter(all.contains).sorted { name($0) < name($1) } }
    static func summary(_ codes: Set<String>) -> String {
        let n = sorted(codes).map(name)
        return n.isEmpty ? "Any" : n.count <= 2 ? n.joined(separator: ", ") : "\(n.count) languages"
    }

    /// Something to read aloud: up to three of the chosen languages, otherwise those this Mac is set to.
    static func reading(_ chosen: Set<String>, mac: [String] = Locale.preferredLanguages) -> String {
        let order = mac.compactMap { Locale(identifier: $0).language.languageCode?.identifier }.filter(all.contains)
        var use = order.filter { chosen.isEmpty || chosen.contains($0) } + sorted(chosen)
        use = use.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        if use.isEmpty { use = ["en"] }
        let n = use.count == 1 ? 4 : 2
        return use.prefix(3).map { l in texts[l]!.prefix(n).joined(separator: ["zh", "ja"].contains(l) ? "" : " ") }.joined(separator: "\n")
    }

    private static let texts: [String: [String]] = [
        "en": ["Today is a good day to try something new.", "The train leaves at half past seven, and I still need to pack my bag.", "After that I will drink a coffee and write the first few lines.", "In the evening I will call my friends and tell them all about it."],
        "de": ["Heute ist ein guter Tag, um etwas Neues auszuprobieren.", "Der Zug fährt um halb acht, und ich muss noch meine Tasche packen.", "Danach trinke ich einen Kaffee und schreibe die ersten Zeilen.", "Am Abend rufe ich meine Freunde an und erzähle ihnen alles."],
        "fr": ["Aujourd’hui est un bon jour pour essayer quelque chose de nouveau.", "Le train part à sept heures et demie, et je dois encore préparer mon sac.", "Ensuite, je boirai un café et j’écrirai les premières lignes.", "Ce soir, j’appellerai mes amis pour tout leur raconter."],
        "es": ["Hoy es un buen día para probar algo nuevo.", "El tren sale a las siete y media, y todavía tengo que preparar mi bolsa.", "Después tomaré un café y escribiré las primeras líneas.", "Por la noche llamaré a mis amigos y se lo contaré todo."],
        "it": ["Oggi è un buon giorno per provare qualcosa di nuovo.", "Il treno parte alle sette e mezza e devo ancora preparare la borsa.", "Poi berrò un caffè e scriverò le prime righe.", "Stasera chiamerò i miei amici e racconterò loro tutto."],
        "pt": ["Hoje é um bom dia para experimentar algo novo.", "O trem sai às sete e meia, e ainda preciso arrumar minha bolsa.", "Depois vou tomar um café e escrever as primeiras linhas.", "À noite vou ligar para os meus amigos e contar tudo."],
        "nl": ["Vandaag is een goede dag om iets nieuws te proberen.", "De trein vertrekt om half acht en ik moet mijn tas nog inpakken.", "Daarna drink ik een kop koffie en schrijf ik de eerste regels.", "Vanavond bel ik mijn vrienden en vertel ik ze alles."],
        "pl": ["Dzisiaj jest dobry dzień, żeby spróbować czegoś nowego.", "Pociąg odjeżdża o wpół do ósmej, a ja muszę jeszcze spakować torbę.", "Potem wypiję kawę i napiszę pierwsze zdania.", "Wieczorem zadzwonię do przyjaciół i wszystko im opowiem."],
        "el": ["Σήμερα είναι μια καλή μέρα για να δοκιμάσω κάτι καινούργιο.", "Το τρένο φεύγει στις επτά και μισή και πρέπει ακόμα να ετοιμάσω την τσάντα μου.", "Μετά θα πιω έναν καφέ και θα γράψω τις πρώτες γραμμές.", "Το βράδυ θα τηλεφωνήσω στους φίλους μου και θα τους τα πω όλα."],
        "ar": ["اليوم يوم جيد لتجربة شيء جديد.", "ينطلق القطار في السابعة والنصف، وما زال عليّ أن أرتب حقيبتي.", "بعد ذلك سأشرب القهوة وأكتب السطور الأولى.", "في المساء سأتصل بأصدقائي وأحكي لهم كل شيء."],
        "ja": ["今日は新しいことを試すのにいい日です。", "電車は七時半に出発しますが、まだかばんの準備ができていません。", "そのあとコーヒーを飲んで、最初の数行を書きます。", "夜には友だちに電話をして、全部話すつもりです。"],
        "zh": ["今天是尝试新事物的好日子。", "火车七点半出发，我还需要收拾我的包。", "然后我会喝一杯咖啡，写下最初的几行字。", "晚上我会给朋友们打电话，把一切都告诉他们。"],
        "ko": ["오늘은 새로운 것을 시도하기에 좋은 날입니다.", "기차는 일곱 시 반에 출발하는데 아직 가방을 싸야 합니다.", "그다음에 커피를 마시고 첫 몇 줄을 쓸 것입니다.", "저녁에는 친구들에게 전화해서 모두 이야기할 거예요."],
        "vi": ["Hôm nay là một ngày tốt để thử một điều mới.", "Tàu khởi hành lúc bảy giờ rưỡi và tôi vẫn còn phải xếp túi.", "Sau đó tôi sẽ uống cà phê và viết những dòng đầu tiên.", "Buổi tối tôi sẽ gọi cho bạn bè và kể cho họ nghe mọi chuyện."],
    ]
}

import Foundation

/// Chi ha fatto un modello, dal solo nome: decide il logo accanto. La stessa
/// regola del computer (`lib/core/services/model_brand.dart`), nello stesso
/// ordine: chi rifà un modello di un altro viene prima, Meta per ultima
/// perché Llama è la base più rifatta. Un nome dubbio non ha logo.
public enum ModelBrand {
    private static let families: [(words: Set<String>, maker: String)] = [
        (["nemotron"], "nvidia"),
        (["deepseek"], "deepseek"),
        (["qwen", "qwq", "qvq", "codeqwen"], "qwen"),
        (
            ["mistral", "mixtral", "ministral", "codestral", "devstral", "magistral", "pixtral", "mathstral", "voxtral"],
            "mistral"
        ),
        (["gemma", "codegemma", "paligemma", "medgemma", "shieldgemma", "embeddinggemma"], "google"),
        (["phi"], "microsoft"),
        (["glm", "chatglm", "codegeex"], "zai"),
        (["granite"], "ibm"),
        (["gptoss"], "openai"),
        (["flux"], "blackforestlabs"),
        (["sd", "sdxl", "stablediffusion"], "stabilityai"),
        (["zimage"], "tongyi"),
        (["wan"], "wanai"),
        (["ltx", "ltxv"], "lightricks"),
        (["hunyuan", "hunyuanvideo"], "tencent"),
        (["minimax"], "minimax"),
        (["krea"], "krea"),
        (["llama", "codellama"], "meta"),
    ]

    /// Due parole che nei nomi dei modelli ne fanno una.
    private static let pairs = [
        ["gpt", "oss"]: "gptoss",
        ["stable", "diffusion"]: "stablediffusion",
        ["z", "image"]: "zimage",
    ]

    /// Il nome del file del logo (`qwen`, `mistral`…), o nil.
    public static func logo(of name: String?) -> String? {
        guard let name else { return nil }
        let words = words(in: name)
        return families.first { !$0.words.isDisjoint(with: words) }?.maker
    }

    /// Le parole intere del nome, senza l'etichetta dopo l'ultimo «:» e senza
    /// `.gguf`: «dolphin» non è «phi».
    static func words(in name: String) -> Set<String> {
        var text = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let colon = text.lastIndex(of: ":") { text = String(text[..<colon]) }
        if text.hasSuffix(".gguf") { text = String(text.dropLast(5)) }
        let words = text.split { !("a"..."z").contains($0) }.map(String.init)
        var all = Set(words)
        for (first, second) in zip(words, words.dropFirst()) {
            if let joined = pairs[[first, second]] { all.insert(joined) }
        }
        return all
    }
}

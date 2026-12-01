/// Paragraphs the app asks the user to type before it will unblock.
public enum Reflections {
    public static let paragraphs: [String] = [
        "Social media rarely gives back as much as it takes. It pulls me into endless feeds designed to keep me reactive instead of intentional. Minutes blur into hours while my real priorities wait. If I choose to unblock it, I accept that I may trade meaningful progress for temporary distraction.",
        "What feels like staying connected often leaves me mentally scattered. Constant updates and notifications fragment my focus and make deep thinking harder. I become a consumer of noise instead of a creator of value. By unblocking it, I knowingly step back into that environment.",
        "The platforms are engineered to maximize engagement, not my well-being. They reward impulsive checking and punish sustained concentration. Over time, this erodes discipline and makes it harder to sit with challenging work. If I remove the block, I accept the risk of weakening my own focus.",
        "Social media amplifies comparison and curated perfection. It can distort my sense of progress and make me feel behind, even when I am not. Instead of building my own path, I get pulled into watching others. Unblocking it means I am willing to manage those mental costs again.",
        "Scrolling feels effortless, but it quietly drains my energy and attention. It replaces boredom, which sparks creativity, with constant stimulation. The result is less patience, less clarity, and less control over my time. If I unblock it, I choose to face that pull consciously.",
        "Each notification competes for my attention and chips away at my ability to stay present. The more I check, the more it becomes a reflex rather than a choice. My goals require focus, but social media rewards distraction. By unblocking it, I acknowledge I may be stepping away from what truly matters.",
        "Social media slowly chips away at my focus, replacing deep work and real presence with endless scrolling. What feels like a short break often turns into lost time I cannot recover. It encourages comparison, distraction, and constant stimulation instead of patience and clarity. If I choose to unblock it, I accept the risk of giving up control over my attention.",
        "Every scroll trains my brain to crave novelty and quick rewards. Instead of building meaningful skills or relationships, I consume fragments of other people's lives. The habit feels harmless in the moment but compounds into hours of distraction. By unblocking it, I acknowledge that I may sacrifice discipline and momentum.",
        "Social media is designed to capture and hold my attention for as long as possible. It replaces intentional action with reactive consumption and weakens my ability to concentrate deeply. Over time, it can increase anxiety, comparison, and mental clutter. If I unblock it now, I am choosing to step back into that cycle.",
        "The promise of connection often turns into isolation behind a screen. I trade real-world progress for curated highlights and endless feeds. My goals, health, and relationships quietly take second place to notifications and updates. Unblocking it means I am willing to face that temptation again.",
        "Each time I open social media, I risk fragmenting my attention and lowering my standards for how I spend my time. It feels easy and effortless, but it rarely leaves me fulfilled. The cost is subtle: less focus, less creativity, less presence. If I remove the block, I accept responsibility for those consequences.",
    ]

    public static func random() -> String {
        paragraphs.randomElement() ?? ""
    }
}

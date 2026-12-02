import SwiftUI

/// Broad buckets that cover most people's to-dos.
enum TaskCategory: String, Codable, CaseIterable, Identifiable {
    case work, school, personal, health, home, errands, money, social

    var id: String { rawValue }

    var title: String {
        switch self {
        case .work: "Work"
        case .school: "School"
        case .personal: "Personal"
        case .health: "Health"
        case .home: "Home"
        case .errands: "Errands"
        case .money: "Money"
        case .social: "Social"
        }
    }

    var symbol: String {
        switch self {
        case .work: "briefcase.fill"
        case .school: "graduationcap.fill"
        case .personal: "person.fill"
        case .health: "heart.fill"
        case .home: "house.fill"
        case .errands: "cart.fill"
        case .money: "creditcard.fill"
        case .social: "bubble.left.and.bubble.right.fill"
        }
    }

    var color: Color {
        switch self {
        // Tuned to sit well on the dark cinematic backdrop.
        case .work: Color(red: 0.45, green: 0.64, blue: 0.98)
        case .school: Color(red: 0.68, green: 0.58, blue: 1.00)
        case .personal: Color(red: 0.36, green: 0.82, blue: 0.80)
        case .health: Color(red: 0.48, green: 0.84, blue: 0.56)
        case .home: Color(red: 0.86, green: 0.69, blue: 0.50)
        case .errands: Color(red: 1.00, green: 0.71, blue: 0.36)
        case .money: Color(red: 0.96, green: 0.84, blue: 0.42)
        case .social: Color(red: 0.98, green: 0.54, blue: 0.70)
        }
    }
}

/// Guesses a category from the words in a task. Typing a hashtag (#school) always wins.
enum CategoryClassifier {
    /// Hashtag aliases → category.
    static let tags: [String: TaskCategory] = [
        "work": .work, "job": .work, "office": .work,
        "school": .school, "class": .school, "uni": .school, "college": .school, "study": .school,
        "personal": .personal, "me": .personal,
        "health": .health, "fitness": .health, "gym": .health,
        "home": .home, "house": .home, "chores": .home,
        "errand": .errands, "errands": .errands, "shopping": .errands,
        "money": .money, "finance": .money, "bills": .money,
        "social": .social, "friends": .social, "family": .social,
    ]

    /// Keyword → weight per category. Multi-word phrases are fine.
    static let keywords: [TaskCategory: [String: Double]] = [
        .school: [
            "homework": 2, "assignment": 2, "essay": 2, "exam": 2, "midterm": 2, "final": 1, "quiz": 2,
            "study": 2, "studying": 2, "lecture": 2, "class": 1.5, "professor": 2, "prof": 1.5, "lab report": 2,
            "thesis": 2, "syllabus": 2, "course": 1.5, "semester": 2, "tutor": 1.5, "textbook": 2,
            "problem set": 2, "pset": 2, "school": 2, "college": 1.5, "university": 1.5, "campus": 1.5,
            "office hours": 2, "teacher": 2, "chapter": 1, "reading": 0.5, "flashcards": 2, "notes": 0.5,
            "math": 1, "chem": 1, "chemistry": 1, "biology": 1, "physics": 1, "calc": 1, "calculus": 1,
            "history": 0.5, "research paper": 2, "paper": 0.7, "canvas": 1, "tuition": 1, "fafsa": 1.5,
            "scholarship": 1.5, "application": 0.5, "presentation": 0.5,
        ],
        .work: [
            "meeting": 2, "standup": 2, "client": 2, "boss": 2, "manager": 1.5, "report": 1, "deck": 1.5,
            "slides": 1, "presentation": 1, "proposal": 1.5, "deadline": 1, "project": 1, "team": 1,
            "coworker": 2, "colleague": 2, "review": 0.7, "pr": 1, "deploy": 2, "sprint": 2, "jira": 2,
            "slack": 1.5, "interview": 1.5, "resume": 1.5, "linkedin": 1.5, "quarterly": 1.5, "contract": 1,
            "office": 1, "shift": 1, "work": 1.5, "job": 1, "email": 0.6, "inbox": 1, "spreadsheet": 1.5,
            "timesheet": 2, "onboarding": 1.5, "stakeholder": 2, "1:1": 2, "one on one": 2, "kpi": 2,
            "roadmap": 1.5, "launch": 1, "ticket": 1, "bug": 1, "code": 1, "pitch": 1.5,
        ],
        .health: [
            "gym": 2, "workout": 2, "work out": 2, "run": 1, "jog": 2, "doctor": 2, "dentist": 2,
            "appointment": 0.5, "therapy": 2, "therapist": 2, "meds": 2, "medication": 2, "pill": 2,
            "prescription": 2, "vitamins": 2, "yoga": 2, "meditate": 2, "meditation": 2, "sleep": 1.5,
            "drink water": 2, "walk": 1, "stretch": 2, "physio": 2, "checkup": 2, "check up": 2,
            "diet": 1.5, "meal prep": 1.5, "eye exam": 2, "workout plan": 2, "lift": 1, "swim": 1.5,
            "hike": 1, "steps": 1, "vaccine": 2, "flu shot": 2, "skincare": 1.5,
        ],
        .home: [
            "clean": 2, "cleaning": 2, "laundry": 2, "dishes": 2, "vacuum": 2, "tidy": 2, "cook": 1.5,
            "trash": 2, "garbage": 2, "recycling": 2, "fix": 1, "repair": 1.5, "plumber": 2,
            "landlord": 1.5, "plants": 1.5, "water the plants": 2, "mow": 2, "lawn": 2, "garden": 1.5,
            "organize": 1, "declutter": 2, "furniture": 1.5, "ikea": 1.5, "dog": 1.5, "cat": 1.5,
            "pet": 1.5, "vet": 2, "litter": 2, "change sheets": 2, "bathroom": 1.5, "kitchen": 1.5,
            "fridge": 1.5, "room": 1, "closet": 1.5, "lightbulb": 2, "filter": 1, "move out": 1.5,
        ],
        .errands: [
            "buy": 2, "pick up": 2, "pickup": 2, "drop off": 2, "groceries": 2, "grocery": 2, "store": 1.5,
            "shop": 1.5, "shopping": 2, "post office": 2, "mail": 1, "package": 1.5, "return": 1.5,
            "amazon": 1.5, "dry cleaning": 2, "car wash": 2, "oil change": 2, "gas": 1, "dmv": 2,
            "haircut": 2, "target": 1, "costco": 2, "walmart": 2, "trader joe": 2, "order": 1,
            "pharmacy": 1, "renew": 1, "passport": 1, "license": 1, "ship": 1, "print": 1,
        ],
        .money: [
            "pay": 2, "bill": 2, "rent": 2, "taxes": 2, "tax": 2, "bank": 2, "budget": 2, "invoice": 2,
            "venmo": 2, "zelle": 2, "paypal": 2, "credit card": 2, "loan": 2, "insurance": 2, "refund": 1.5,
            "reimburse": 2, "reimbursement": 2, "subscription": 1.5, "transfer": 1, "savings": 2, "save": 0.5,
            "invest": 2, "mortgage": 2, "tuition": 1, "fafsa": 1, "expense": 2, "expenses": 2, "w2": 2,
            "receipt": 1.5, "utilities": 2, "electric bill": 2, "deposit": 1.5, "401k": 2, "ira": 2,
        ],
        .social: [
            "mom": 2, "dad": 2, "parents": 2, "grandma": 2, "grandpa": 2, "brother": 2, "sister": 2,
            "friend": 2, "friends": 2, "birthday": 2, "gift": 1.5, "party": 2, "dinner with": 2,
            "lunch with": 2, "coffee with": 2, "text": 1, "call": 0.7, "reply": 0.7, "rsvp": 2,
            "wedding": 2, "date": 1, "hang out": 2, "visit": 1, "invite": 1.5, "thank you": 1.5,
            "catch up": 1.5, "family": 2, "cousin": 2, "aunt": 2, "uncle": 2, "girlfriend": 2,
            "boyfriend": 2, "wife": 2, "husband": 2, "partner": 1, "roommate": 1.5, "anniversary": 2,
        ],
        .personal: [
            "journal": 2, "hobby": 2, "learn": 1, "practice": 1, "guitar": 2, "piano": 2, "read": 1,
            "book": 1, "vacation": 2, "travel": 2, "trip": 1.5, "pack": 1.5, "flight": 1.5, "hotel": 1.5,
            "plan": 0.5, "goals": 1.5, "photos": 1.5, "draw": 1.5, "paint": 1.5, "write": 0.7,
            "podcast": 1.5, "movie": 1, "declutter phone": 2, "backup": 1, "update": 0.5,
        ],
    ]

    private static let hashtag = try! NSRegularExpression(pattern: #"(^|\s)#([A-Za-z]+)\b"#)

    /// Removes a recognised hashtag from the text and returns the category it names.
    static func extractTag(from text: String) -> (TaskCategory?, String) {
        let ns = text as NSString
        for match in hashtag.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let word = ns.substring(with: match.range(at: 2)).lowercased()
            if let category = tags[word] {
                return (category, ns.replacingCharacters(in: match.range, with: " "))
            }
        }
        return (nil, text)
    }

    static func classify(_ text: String) -> TaskCategory {
        let normalized = " " + text.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: #"[^a-z0-9:]+"#, with: " ", options: .regularExpression) + " "

        var best: (TaskCategory, Double) = (.personal, 0)
        for category in TaskCategory.allCases {
            var score = 0.0
            for (word, weight) in keywords[category] ?? [:] {
                if normalized.contains(" \(word) ") || normalized.contains(" \(word)s ") {
                    score += weight
                }
            }
            if score > best.1 { best = (category, score) }
        }
        return best.0
    }
}

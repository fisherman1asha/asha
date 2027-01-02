// The eleven themes, with the Mac version's colours (AshaTheme.palette).
use serde_json::{json, Value};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Rgb(pub u8, pub u8, pub u8);

impl Rgb {
    fn hex(value: u32) -> Rgb {
        Rgb((value >> 16) as u8, (value >> 8) as u8, value as u8)
    }
    pub fn css(self, alpha: f64) -> String {
        format!("rgba({},{},{},{})", self.0, self.1, self.2, alpha)
    }
    pub fn hex_string(self) -> String {
        format!("#{:02x}{:02x}{:02x}", self.0, self.1, self.2)
    }
    fn blend(self, other: Rgb, fraction: f64) -> Rgb {
        let mix = |a: u8, b: u8| (a as f64 + (b as f64 - a as f64) * fraction).round() as u8;
        Rgb(mix(self.0, other.0), mix(self.1, other.1), mix(self.2, other.2))
    }
}

pub struct Theme {
    pub name: &'static str,
    pub title: &'static str,
    pub caption: &'static str,
    pub light: bool,
    pub background: Rgb,
    pub surface: Rgb,
    pub text: Rgb,
    pub secondary: Rgb,
    pub accent: Rgb,
}

const LIST: &[(&str, &str, &str, bool, [u32; 5])] = &[
    ("nature", "Nature 🌿", "Breathe.", true, [0xE8F0E5, 0xD8E5D3, 0x355840, 0x527759, 0x73986D]),
    ("minimalist", "Minimalist 🤍", "Less is more.", true, [0xF5F5F2, 0xE7E7E2, 0x353738, 0x686C6E, 0x696F72]),
    ("fisherman", "Fisherman 💎", "Signature.", false, [0x0F1726, 0x172740, 0xE2EDFF, 0x9EC5FF, 0x337BE7]),
    ("hacker", "Hacker 🔥", "Take control.", false, [0x09120F, 0x102D21, 0xA5F2C9, 0x6ADFA4, 0x36D989]),
    ("midnight", "Midnight 🌙", "Stay focused.", false, [0x171727, 0x24243D, 0xE2DFFA, 0xB8B5E9, 0x8179D2]),
    ("ocean", "Ocean 🌊", "Find your flow.", true, [0xDCEFF3, 0xC5E4ED, 0x245D71, 0x366F84, 0x438DA5]),
    ("rose", "Rose 🌸", "Feel inspired.", true, [0xF9E8EE, 0xF0D3DF, 0x82415C, 0x9F5470, 0xB9688A]),
    ("graphite", "Graphite 🪨", "Pure precision.", false, [0x26292D, 0x34383E, 0xE2E3E5, 0xB3BAC3, 0x98A2AF]),
    ("sunset", "Sunset 🌅", "Create freely.", true, [0xFFF0DF, 0xFFE0BF, 0x8D4826, 0xA45A32, 0xD3763E]),
    ("riviera", "Côte d’Azur 🛥️", "Old money. New house.", true, [0xF7F1E3, 0xEADFC8, 0x0E2A47, 0x2F6E8E, 0xA67C2E]),
    ("gamer", "Gamer 🎮", "Your neon. Your game.", false, [0x070A12, 0x111827, 0xE4EEFF, 0xA8B7D1, 0x00E5FF]),
];

pub fn all() -> Vec<Theme> {
    LIST.iter()
        .map(|(name, title, caption, light, c)| Theme {
            name,
            title,
            caption,
            light: *light,
            background: Rgb::hex(c[0]),
            surface: Rgb::hex(c[1]),
            text: Rgb::hex(c[2]),
            secondary: Rgb::hex(c[3]),
            accent: Rgb::hex(c[4]),
        })
        .collect()
}

pub fn named(name: Option<&str>) -> Theme {
    let mut themes = all();
    let index = name.and_then(|n| themes.iter().position(|t| t.name == n)).unwrap_or(2);
    themes.swap_remove(index)
}

impl Theme {
    pub fn warning(&self) -> Rgb {
        if self.light { Rgb::hex(0xA5511B) } else { Rgb::hex(0xFFB76B) }
    }
    pub fn glass_tint(&self) -> Rgb {
        self.background.blend(self.accent, if self.name == "gamer" { 0.2 } else { 0.12 })
    }
    // What the chrome page receives in update().theme.
    pub fn chrome(&self) -> Value {
        let line_alpha = if self.name == "gamer" { 0.7 } else { 0.24 };
        json!({
            "name": self.name,
            "light": self.light,
            "tokens": {
                "background": self.background.css(1.0),
                "surface": self.surface.css(1.0),
                "text": self.text.css(1.0),
                "secondary": self.secondary.css(1.0),
                "accent": self.accent.css(1.0),
                "warning": self.warning().css(1.0),
                "line": self.accent.css(line_alpha),
                "glass-tint": self.glass_tint().css(1.0),
                "capsule-tint": self.glass_tint().css(0.28),
            }
        })
    }
}

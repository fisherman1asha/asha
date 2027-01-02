import AppKit
import WebKit

// Keyboard on the page, as Vimium does it: F labels everything clickable and
// typing a label clicks it; Shift-F first shows what appears only under the
// pointer. Escape cancels. Keys typed into fields are left alone.
enum AshaHints {
    static var userScript: WKUserScript {
        WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    static let script = #"""
    (() => {
      if (window.__ashaHints) return;
      window.__ashaHints = true;
      const letters = "sadfjklewcmpgh";
      let hints = null, typed = "", layer = null, reveal = null;
      const editable = el => el && (el.isContentEditable || /^(input|textarea|select)$/i.test(el.tagName));
      const selector = 'a[href],button,input:not([type=hidden]),select,textarea,summary,label[for],[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[role=radio],[role=option],[role=switch],[onclick],[tabindex]:not([tabindex="-1"]),[contenteditable=""],[contenteditable=true]';
      function revealHidden() {
        const rules = [];
        for (const sheet of document.styleSheets) {
          let list; try { list = sheet.cssRules; } catch { continue; }
          for (const rule of list || []) {
            if (rule.selectorText && rule.selectorText.includes(":hover")) rules.push(rule.selectorText.replace(/:hover/g, "") + "{" + rule.style.cssText + "}");
          }
        }
        reveal = document.createElement("style");
        reveal.textContent = rules.join("\n");
        document.documentElement.appendChild(reveal);
      }
      function candidates(all) {
        const found = new Set(document.querySelectorAll(selector));
        let n = 0;
        for (const el of document.body ? document.body.querySelectorAll("div,span,li,img,svg,i") : []) {
          if (++n > 4000) break;
          if (getComputedStyle(el).cursor === "pointer" && !(el.parentElement && getComputedStyle(el.parentElement).cursor === "pointer")) found.add(el);
        }
        const out = [], W = innerWidth, H = innerHeight;
        for (const el of found) {
          const r = el.getBoundingClientRect();
          if (r.width < 3 || r.height < 3 || r.bottom < 0 || r.right < 0 || r.top > H || r.left > W) continue;
          const style = getComputedStyle(el);
          if (style.display === "none") continue;
          if (!all) {
            if (style.visibility === "hidden" || Number(style.opacity) === 0) continue;
            const x = Math.min(Math.max(r.left + r.width / 2, 0), W - 1), y = Math.min(Math.max(r.top + r.height / 2, 0), H - 1);
            const top = document.elementFromPoint(x, y);
            if (top && top !== el && !el.contains(top) && !top.contains(el)) continue;
          }
          out.push([el, r]);
        }
        return out;
      }
      function labels(count) {
        let length = 1;
        while (Math.pow(letters.length, length) < count) length++;
        const out = [];
        for (let i = 0; out.length < count; i++) {
          let s = "", v = i;
          for (let k = 0; k < length; k++) { s = letters[v % letters.length] + s; v = Math.floor(v / letters.length); }
          out.push(s);
        }
        return out;
      }
      function show(all) {
        if (all) revealHidden();
        const items = candidates(all);
        if (!items.length) { hide(); return; }
        layer = document.createElement("div");
        layer.style.cssText = "position:fixed;inset:0;z-index:2147483647;pointer-events:none;";
        const names = labels(items.length);
        hints = items.map(([el, r], i) => {
          const tag = document.createElement("span");
          tag.textContent = names[i].toUpperCase();
          tag.style.cssText = `position:fixed;left:${Math.max(r.left, 0)}px;top:${Math.max(r.top, 0)}px;font:600 11px -apple-system,system-ui,sans-serif;line-height:14px;padding:1px 4px;border-radius:4px;background:#111;color:#fff;box-shadow:0 0 0 1px rgba(255,255,255,.6);letter-spacing:.5px;`;
          layer.appendChild(tag);
          return { el, name: names[i], tag };
        });
        document.documentElement.appendChild(layer);
        typed = "";
      }
      function hide() {
        layer?.remove(); reveal?.remove();
        layer = null; reveal = null; hints = null; typed = "";
      }
      function activate(el, background) {
        hide();
        if (editable(el)) { el.focus(); return; }
        const r = el.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
        const options = { bubbles: true, cancelable: true, view: window, clientX: x, clientY: y, button: 0, metaKey: background };
        for (const type of ["pointerover", "mouseover", "pointerdown", "mousedown", "pointerup", "mouseup"]) {
          el.dispatchEvent(type.startsWith("pointer") ? new PointerEvent(type, { ...options, pointerType: "mouse", isPrimary: true }) : new MouseEvent(type, options));
        }
        if (el.focus) el.focus({ preventScroll: true });
        el.dispatchEvent(new MouseEvent("click", options));
      }
      // The field may stand inside a component (Asha's own view, YouTube, Reddit): from outside only its shell shows.
      const writing = e => {
        let el = document.activeElement;
        while (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement;
        return [el, e.target, e.composedPath()[0]].some(x => editable(x) || x?.closest?.("[contenteditable]:not([contenteditable=false]), [role=textbox], [role=searchbox], [role=combobox]"));
      };
      // By the key's place, so the Russian layout works the same.
      const letterOf = e => /^Key[A-Z]$/.test(e.code) ? e.code.slice(3).toLowerCase() : "";
      addEventListener("keydown", e => {
        if (hints) {
          e.preventDefault(); e.stopImmediatePropagation();
          if (e.key === "Escape") return hide();
          if (e.key === "Backspace") typed = typed.slice(0, -1);
          else if (letters.includes(letterOf(e)) && letterOf(e)) typed += letterOf(e);
          else return;
          const left = hints.filter(h => h.name.startsWith(typed));
          for (const h of hints) {
            const on = h.name.startsWith(typed);
            h.tag.style.display = on ? "" : "none";
            if (on) {
              const done = document.createElement("span");
              done.style.opacity = ".45";
              done.textContent = h.name.slice(0, typed.length).toUpperCase();
              h.tag.replaceChildren(done, h.name.slice(typed.length).toUpperCase());
            }
          }
          if (left.length === 1 && left[0].name === typed) activate(left[0].el, e.shiftKey);
          else if (!left.length) hide();
          return;
        }
        if (e.metaKey || e.ctrlKey || e.altKey || e.repeat || writing(e)) return;
        if (letterOf(e) === "f") {
          e.preventDefault(); e.stopImmediatePropagation();
          show(e.shiftKey);
        }
      }, true);
      addEventListener("scroll", () => { if (hints) hide(); }, true);
    })();
    """#
}

// Focus stays where the user put it. A site may not move the caret into a
// field on its own (autofocus, or focus() with no click or key just before),
// so keys reach Asha's shortcuts and the page until the user picks a field.
// Escape twice in a row leaves whatever has focus; one Escape stays the site's.
enum AshaFocusGuard {
    static var userScript: WKUserScript {
        WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    static let script = #"""
    (() => {
      if (window.__ashaFocusGuard || location.protocol === "browser:") return;
      window.__ashaFocusGuard = true;
      const editable = el => !!el && (el.isContentEditable || /^(input|textarea|select)$/i.test(el.tagName));
      const deepActive = () => { let el = document.activeElement; while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement; return el; };
      let lastInput = -1e9, lastEscape = -1e9, chosen = null;
      const fresh = () => performance.now() - lastInput < 1000;
      const mark = e => { if (e.isTrusted) lastInput = performance.now(); };
      for (const type of ["pointerdown", "mousedown", "touchstart"]) addEventListener(type, mark, true);
      addEventListener("keydown", e => {
        if (!e.isTrusted) return;
        if (e.key !== "Escape") { lastEscape = -1e9; lastInput = performance.now(); return; }
        if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || e.repeat) return;
        const now = performance.now();
        if (now - lastEscape > 500) { lastEscape = now; return; }
        lastEscape = -1e9;
        const el = deepActive();
        if (!el || el === document.body || el === document.documentElement) return;
        e.preventDefault(); e.stopImmediatePropagation();
        chosen = null;
        el.blur();
        getSelection()?.removeAllRanges();
      }, true);
      addEventListener("focusin", e => {
        const el = e.composedPath()[0];
        if (!editable(el) || el === chosen) return;
        if (fresh()) { chosen = el; return; }
        el.blur();
      }, true);
      const early = deepActive();
      if (editable(early) && !fresh()) early.blur();
    })();
    """#
}

// A pointer driven by the keyboard, for what labels can't reach: arrows move
// it (Shift faster, Option finer), Return clicks, Command-Return right-clicks,
// Escape ends. Moving it hovers, so hidden buttons show as under a mouse.
final class AshaKeyboardMouse {
    static let shared = AshaKeyboardMouse()
    private weak var window: NSWindow?
    private var monitor: Any?
    private var point = NSPoint.zero
    private let ring = AshaMouseRing(frame: NSRect(x: 0, y: 0, width: 22, height: 22))

    var isActive: Bool { monitor != nil }

    func toggle(in window: NSWindow?) {
        if isActive { stop(); return }
        guard let window, let content = window.contentView else { return }
        self.window = window
        let inside = window.mouseLocationOutsideOfEventStream
        point = content.bounds.contains(inside) ? inside : NSPoint(x: content.bounds.midX, y: content.bounds.midY)
        content.addSubview(ring, positioned: .above, relativeTo: nil)
        place()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        ring.removeFromSuperview()
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        // Option-Command-M again turns it off, before anything else sees the key.
        if event.keyCode == 46, flags.contains(.command), flags.contains(.option) { stop(); return true }
        let step: CGFloat = flags.contains(.shift) ? 80 : flags.contains(.option) ? 4 : 18
        switch Int(event.keyCode) {
        case 123: move(-step, 0)
        case 124: move(step, 0)
        case 125: move(0, -step)
        case 126: move(0, step)
        case 36, 76, 49: click(right: flags.contains(.command))
        case 53: stop()
        default: return false
        }
        return true
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) {
        guard let content = window?.contentView else { return }
        point.x = min(max(point.x + dx, 1), content.bounds.width - 1)
        point.y = min(max(point.y + dy, 1), content.bounds.height - 1)
        place()
        send(.mouseMoved)
    }

    private func place() {
        ring.setFrameOrigin(NSPoint(x: point.x - ring.frame.width / 2, y: point.y - ring.frame.height / 2))
    }

    private func click(right: Bool) {
        send(right ? .rightMouseDown : .leftMouseDown)
        if !right { send(.leftMouseUp) }
    }

    private func send(_ type: NSEvent.EventType) {
        guard let window, let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .mouseMoved ? 0 : 1) else { return }
        if type == .mouseMoved {
            // Hover goes to the view under the point, as a real pointer's would.
            ring.isHidden = true
            let view = window.contentView?.hitTest(window.contentView!.convert(point, from: nil))
            ring.isHidden = false
            view?.mouseMoved(with: event)
        } else {
            window.sendEvent(event)
        }
    }
}

final class AshaMouseRing: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3))
        ring.lineWidth = 3
        NSColor.white.setStroke(); ring.stroke()
        ring.lineWidth = 1.5
        NSColor.black.setStroke(); ring.stroke()
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - 1.5, y: bounds.midY - 1.5, width: 3, height: 3)).fill()
    }
}

// The address as steps down the sidebar, one per line:
//   soundcloud.com
//     › you
//       › likes
// Each step opens its level. Used when the address bar moves into the sidebar.
final class AshaAddressSteps: NSView {
    var onOpen: ((URL) -> Void)?
    // A click beside the steps opens the field to type an address.
    var onEdit: (() -> Void)?
    private let stack = NSStackView()

    override func mouseDown(with event: NSEvent) { onEdit?() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    // The steps for an address: the site, then each part of the path.
    static func steps(for url: URL) -> [(title: String, url: URL)] {
        guard let scheme = url.scheme, scheme == "http" || scheme == "https", let host = url.host else { return [] }
        var steps: [(String, URL)] = []
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = url.port
        components.path = "/"
        if let root = components.url { steps.append((host.replacingOccurrences(of: "www.", with: ""), root)) }
        var path = ""
        for part in url.pathComponents.dropFirst() where !part.isEmpty && part != "/" {
            path += "/" + part
            components.path = path
            if let step = components.url { steps.append((part.removingPercentEncoding ?? part, step)) }
        }
        if steps.count > 7 { steps = Array(steps.prefix(2)) + [("…", steps[steps.count - 4].1)] + Array(steps.suffix(3)) }
        return steps
    }

    func show(_ url: URL, fallback: String) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let palette = AshaThemeStore.shared.selected.palette
        let steps = Self.steps(for: url)
        if steps.isEmpty {
            let label = NSTextField(labelWithString: fallback)
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            label.textColor = palette.text
            label.lineBreakMode = .byTruncatingMiddle
            stack.addArrangedSubview(label)
            return
        }
        for (index, step) in steps.enumerated() {
            let last = index == steps.count - 1
            let title = (index == 0 ? "" : "› ") + step.title
            let button = NSButton(title: title, target: nil, action: nil)
            button.isBordered = false
            button.alignment = .left
            button.lineBreakMode = .byTruncatingMiddle
            button.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: index == 0 ? 13 : 12.5, weight: last || index == 0 ? .semibold : .regular),
                .foregroundColor: last ? palette.text : palette.secondary
            ])
            button.toolTip = step.url.absoluteString
            button.setAccessibilityLabel(step.title)
            let target = step.url
            button.onPress { [weak self] in self?.onOpen?(target) }
            button.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(button)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: CGFloat(min(index, 6)) * 10),
                button.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor),
                button.heightAnchor.constraint(equalToConstant: 19)
            ])
            // Above the stack's own wish to be narrow, or a short name is cut with room to spare.
            button.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(490), for: .horizontal)
        }
    }
}

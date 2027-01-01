#!/usr/bin/env python3
"""Create a single staged homepage, without network access or deployment.
Pinned to a reviewed original HTML, legacy dependency graph and release manifest.
Unexpected inputs stop before writing. Only public resources are required.
"""
from pathlib import Path
import hashlib, json, os, re, tempfile, sys

HERE = Path(__file__).resolve().parent
OLD_HASH = '5158201bf1b33be7f602993f6762aaa3f421bf86328165f91886610f14bafdd6'
NEW_HASH = '3b9d1e022d0aa4bddeb2ad363f95d8bfd28ac6cd79063751a15e73c05b422431'
MANIFEST_HASH = '7e4b890215db6b041f73763e62d5ae5e4e43ce899a723f0afc7e8c914d7fe115'
OLD_DEPENDENCIES = {
    "assets/css/AppNavBar-DAID9I_0.css": "e4255fa03767db8acc1d5a15136cb980df20bbf266fb5c090284c055c1f632ef",
    "assets/css/AuthDoneView-B7aVSZ1j.css": "3c4e670c80f3ce790d8136b2674632ed28675f4fb4a497c60261991d7f5b55d5",
    "assets/css/ConsentView-BW2YtUqH.css": "0ae2c77d9e5c4ee0704047396d4253551a1b6beabb2bd3cf7ebec9b884ba4ca1",
    "assets/css/FeedbackHistoryView-D3oBWW1J.css": "d268b924d06164602a3fb265b6a80baf08b81e07b5648d269a3587e086c4a9b7",
    "assets/css/FeedbackView-BFRnrTv6.css": "0a288f4387a99aefe4886898e5364f5482fec1c866355354e0a08a87a9e20a93",
    "assets/css/ForgotPasswordView-D5Ow5pDx.css": "027faeaa497d5fbc4f984587d286eaa71628b6cdaf96c395e1797efe4f74d7d0",
    "assets/css/LoginView-CAKvhyMH.css": "e90ad14ef04805d39d896f7dc2c38e0b1f1d38c3ee8378a2657039ae82c721ff",
    "assets/css/RegisterView-Bl983xOX.css": "131daa89946307c6b1941ce235b993aafbbbce53ca29884e48ddfe3afe61aafa",
    "assets/css/VerifyEmailView-BRQhLFjl.css": "0b8dd3f5e366adf9b56bd646bacfab25f9cf7675c8f50c8967eca79d2898fb15",
    "assets/css/WorkHappyView-C3VSgJ-5.css": "ddd561946345694b136fe288a3af90a1656c1e559cdf632250e5d451299bd4cb",
    "assets/css/index-k32vl-NJ.css": "6e04d55b2d9b6f764dabdede7a2415ea82107173ae3ae98ddbccab69cbde6929",
    "assets/js/AppNavBar-cY3VU6Vn.js": "7ba3bf9d0037f05b84cfa9cdd91eeb68a8595014ea16a3b8e62fe6e59757813d",
    "assets/js/AuthDoneView-DVxLxkEP.js": "adb7b149bacd892d8e068fd4cd13a35975706a2e94b19acdd3ff61b64db98d08",
    "assets/js/ConsentView-BSrtVDGq.js": "7adc149c603c4b0e13c59f226f311f6d65b1bd327f6388c47f07f398f049e5e5",
    "assets/js/FeedbackHistoryView-DxYURuk7.js": "d234a2cef3e4b1e5cfe33829726b016a484b237fcf451664c21b93b1fbd60a00",
    "assets/js/FeedbackView-Ck5dyYt-.js": "aa05b2004078275c0656f1492c0e3a7cdc01db715a016431e34dfb00ba1d55d5",
    "assets/js/ForgotPasswordView-CH0qzZki.js": "f463b6d7c833790038efcb1f49d59bc1f296727bdb31e599b052df9da0623f46",
    "assets/js/LoginView-Dj8wbYt3.js": "20e2ea25d9467c999bfae0bd00f8e0cf2880996f4f2e7a876b27750f6901fbf5",
    "assets/js/RegisterView-Dc3TPxa5.js": "ee4e54bb26cc943134ee3a1bd07a5f395d4ea3880863033e27e315177bc591d3",
    "assets/js/VerifyEmailView-B4fITD0c.js": "dfeddb644298cd7e8b898b62010b8466474fade65a87b04b082dff935fa85b16",
    "assets/js/WorkHappyView-CMLXAD27.js": "81d6dfa3e711c0fcfbfac55087c20f9e0d8c0f0af199c0eb7efa86b341ef445b",
    "assets/js/_plugin-vue_export-helper-BMQQWPAP.js": "9a9dd35dbd31c142d13bd1b61c01b8d54eff0f47aadb8bbbe91010af0cd4bd03",
    "assets/js/http-DgFzTkFR.js": "28b3a91b9740af0dac6f1881d68ff650d485cecb330f376a66279de6489624db",
    "assets/js/index-C4wfudl2.js": "2b09f10d104057a5313cd9505d0fdb7417c7ab0b4bd24f65df6d4c6936ba34f2",
    "assets/js/index-D8ABvSej.js": "e990f047a754d47ec246deb84bf6fca94d3f95d1005578e023bac8febe347595",
    "assets/js/useAuthFlow-DYrsiLXb.js": "eca871fc5ded7ec9731bfbde86bf05b7d269db9984531139e9953935d85a36b5",
    "assets/js/validate-OfCJ-JZl.js": "c5bfa08085a4994ca265392dbd9f5c41f712f76cada0aad91ab35e85806c7f23",
    "assets/js/vue-Del54ilA.js": "985933220ed03e7810e7bfffe712365bf00e4dbdcee56baa58c41dd2b89eac45"
}
ENTRY = re.compile(
    r'    <script type="module" crossorigin src="/assets/js/index-[\w-]+\.js"></script>\n'
    r'(?:    <link rel="modulepreload" crossorigin href="/assets/js/[\w.-]+\.js">\n){2}'
    r'    <link rel="stylesheet" crossorigin href="/assets/css/index-[\w-]+\.css">\n'
)

def expect(condition, label):
    if not condition:
        raise ValueError(label)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def read_checked(file, expected):
    expect(not file.is_symlink() and file.is_file(), 'Missing input or symbolic link: ' + file.name)
    raw = file.read_bytes()
    expect(digest(raw) == expected, 'Source changed. Stop and review: ' + file.name)
    return raw.decode('utf-8')

def exact_slice(text, start, stop):
    expect(text.count(start) == text.count(stop) == 1, 'Legacy source markers changed')
    first, last = text.index(start), text.index(stop)
    expect(0 <= first < last, 'Legacy source markers out of order')
    return text[first:last]

def encode_tags(tags):
    # Literal markup from verified static assets only. Never interpolate a URL parameter.
    return json.dumps(tags, ensure_ascii=True).replace('<', '\\u003c')

def render():
    old = read_checked(HERE / 'before-index.html', OLD_HASH)
    new = read_checked(HERE / 'h5/web/index.html', NEW_HASH)
    manifest = read_checked(HERE / 'h5/SHA256SUMS', MANIFEST_HASH)
    staged = {}
    for line in manifest.splitlines():
        expected, rel = line.split('  ', 1)
        if not rel.startswith('web/'):
            continue
        expect(re.fullmatch(r'web/(?:assets/(?:css|js)/[\w.-]+\.(?:js|css)|(?:index|admin)\.html)', rel), 'Unexpected asset')
        read_checked(HERE / 'h5' / rel, expected)
        staged[rel[4:]] = expected
    expect(len(OLD_DEPENDENCIES) == 28, 'Incomplete legacy graph')
    legacy = {}
    for rel, expected in OLD_DEPENDENCIES.items():
        legacy[rel] = read_checked(HERE / 'legacy/web' / rel, expected)
        expect(rel not in staged or staged[rel] == expected, 'Conflicting immutable resource: ' + rel)
    for page, assets in ((old, legacy), (new, staged)):
        entries = ENTRY.findall(page)
        expect(len(entries) == 1 and page.count('type="module"') == 1, 'Wrong module count')
        urls = re.findall(r'(?:src|href)="/([^"]+)"', entries[0])
        expect(len(urls) == 4 and all(name in assets for name in urls), 'Incomplete entrypoint')
    base_tags = ENTRY.search(old).group()
    feedback_tags = ENTRY.search(new).group()

    # Reuse exactly the original app's color, navigation and launch parameter functions.
    # No Vue imports, mounting, identity calls, old application code or remote code evaluation.
    source = legacy['assets/js/index-D8ABvSej.js']
    helpers = exact_slice(source, 'var re=Object.defineProperty;', ';import{_ as ne}') + ';'
    theme = exact_slice(source, 'const Oe=/^#?', 'const X=I();')
    expect(not re.search(r'(?i)</script|fetch\(|import\s*\(|XMLHttpRequest|\.mount\(', helpers + theme),
           'Unexpected code in the original theme routines')
    shim = """
    <script>
    (function () {
      'use strict';
      function appFeedback() {
        var h = location.hash, pos = h.indexOf('?');
        if (pos === -1 || !/^#\\/feedback(?:\\/history)?\\/?$/.test(h.slice(0, pos))) return false;
        return new URLSearchParams(h.slice(pos + 1)).has('app');
      }
      var selected = appFeedback(), switching = false;
      function switchEntry(event) {
        if (!switching && appFeedback() === selected) return;
        if (event && event.stopImmediatePropagation) event.stopImmediatePropagation();
        if (switching) return;
        switching = true;
        location.reload();
      }
      window.addEventListener('popstate', switchEntry, true);
      window.addEventListener('hashchange', switchEntry, true);
      window.addEventListener('pageshow', switchEntry, true);
      if (window.navigation && window.navigation.addEventListener) {
        window.navigation.addEventListener('currententrychange', switchEntry);
      }
      // Parser-inserted static tags keep native module defer, CORS and CSS load ordering.
      // Use only pinned literal markup, not the fragment, pathname or API data.
      if (!selected) {
        document.write(__ORIGINAL_ENTRIES__);
        return;
      }
      (function () {
        __LEGACY_THEME__
        var settings = I();
        ze(settings);
        var root = document.documentElement;
        if (!Be()) {
          root.style.setProperty('--nav-height', '0px');
          root.setAttribute('data-feedback-hide-nav', '');
        }
        if (Object.keys(settings.theme).length || Q(settings.clientId) !== J) {
          root.setAttribute('data-feedback-themed', '');
        }
        window.addEventListener('hashchange', function () {
          if (!switching && He()) location.reload();
        });
      })();
      document.write(__FEEDBACK_ENTRIES__);
    })();
    </script>
"""
    adapter = """<style>
      html[data-feedback-hide-nav] #app .nav {display:none}
      html[data-feedback-themed] #app .nav {background:var(--color-bg)}
      html[data-feedback-themed] #app .nav-btn,
      html[data-feedback-themed] #app .chip {color:var(--color-text)}
      html[data-feedback-themed] #app .chip.active {color:var(--color-chip-active-text)}
      html[data-feedback-themed] #app .footer {background:linear-gradient(180deg,var(--color-bg-transparent),var(--color-bg) 28%)}
      html[data-feedback-themed] #app .submit {color:var(--color-on-primary)}
      html[data-feedback-themed] #app .privacy,
      html[data-feedback-themed] #app .source,
      html[data-feedback-themed] #app .counter {color:var(--color-text-secondary)}
      html[data-feedback-themed] #app input::placeholder,
      html[data-feedback-themed] #app textarea::placeholder,
      html[data-feedback-themed] #app .add {color:var(--color-placeholder)}
    </style>"""
    shim = (shim.replace('__ORIGINAL_ENTRIES__', encode_tags(base_tags))
                .replace('__LEGACY_THEME__', helpers + theme)
                .replace('__FEEDBACK_ENTRIES__', encode_tags(feedback_tags + adapter)))
    candidate = old.replace(base_tags, shim)
    expect(candidate.replace(shim, base_tags) == old and candidate.count(shim) == 1, 'Unexpected HTML changes')
    expect(candidate.count('</script>') == old.count('</script>'), 'Unexpected end tag')
    return candidate.encode('utf-8')

def main():
    data = render()
    dest = HERE / 'merged-index.html'
    if sys.argv[1:] == ['--verify']:
        expect(not dest.is_symlink() and dest.read_bytes() == data, 'Staged file differs from validated merge')
    elif not sys.argv[1:]:
        expect(not dest.is_symlink() and (not dest.exists() or dest.read_bytes() == data), 'Refusing to overwrite an unrelated output')
        with tempfile.NamedTemporaryFile(dir=HERE, delete=False) as tmp:
            tmp.write(data)
            tmp.flush()
            os.fchmod(tmp.fileno(), 0o644)
        os.replace(tmp.name, dest)
    else:
        raise ValueError('Usage: python3 merge-feedback-index.py [--verify]')
    print(digest(data), dest)

if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError) as error:
        raise SystemExit(str(error))

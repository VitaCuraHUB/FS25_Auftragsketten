# Offline-Tests mit echtem Lua 5.1 (lupa) gegen die Nachbauten des Spiels in tests/stubs*.lua.
#   python -I tests\run.py                      scenarios und alle test_*.lua
#   python -I tests\run.py br163 test_a_lohn    nur diese Dateien
# Jede Testdatei laeuft in einem eigenen Prozess mit frischer Spielwelt, alle gleichzeitig. Geladen werden stubs.lua,
# alle stubs_*.lua, die Dateien aus modDesc.xml, dann die Testdatei. Sie gibt die Anzahl ihrer Fehler zurueck.
import glob, os, re, sys
from concurrent.futures import ProcessPoolExecutor
import importlib, os; lupa = importlib.import_module('lupa.' + os.environ.get('LUA', 'lua51'))   # LUA=luajit21 ist schneller, aber test_e_feld haengt dort am Zufall

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
tests = os.path.join(root, "tests")

def run_test(name, out):
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.realPrintFn = out
    compile_lua = lua.execute("return function(src, name) local f, err = loadstring(src, name) if not f then error(err, 0) end return f end")

    def run_file(path):
        with open(path, encoding="utf-8") as f:
            return compile_lua(f.read(), "@" + os.path.basename(path))()

    for path in [os.path.join(tests, "stubs.lua")] + sorted(glob.glob(os.path.join(tests, "stubs_*.lua"))):
        run_file(path)
    # deutsche Texte der Mod
    with open(os.path.join(root, "l10n", "translation_de.xml"), encoding="utf-8") as f:
        for key, text in re.findall(r'<text name="([^"]+)" text="([^"]*)"', f.read()):
            g.g_i18n.texts[key] = text.replace("&quot;", '"')
    with open(os.path.join(root, "modDesc.xml"), encoding="utf-8") as f:
        for src in re.findall(r'<sourceFile filename="([^"]+)"', f.read()):
            run_file(os.path.join(root, src.replace("/", os.sep)))
    g.dofileFn = lambda file: run_file(os.path.join(tests, file))
    with open(os.path.join(root, "modDesc.xml"), encoding="utf-8") as f:
        g.MOD_VERSION = re.search(r"<version>([0-9.]+)</version>", f.read()).group(1)
    if name not in ("test_a_lohnkurve", "br163", "test_b_lose", "test_d_angebote", "test_a_wahl"):
        run_file(os.path.join(tests, "lohn_bis_0_9_0.lua"))
    if not name.startswith("test_e_"):
        run_file(os.path.join(tests, "feld_aus.lua"))
    # die neuen Bausteine legen eigene Angebote an: aeltere Tests zaehlen ohne sie (ihre Tests schalten sie selbst an)
    if name not in ("test_e_ganz", "test_e_anzeige", "test_e_ersatz", "test_e_story", "test_e_events", "test_e_stall", "test_e_projekt", "test_e_besonderes", "test_e_angriff", "test_e_ruhe", "test_e_knopf"):
        run_file(os.path.join(tests, "geschichten_aus.lua"))
    fails = run_file(os.path.join(tests, name + ".lua"))
    if not isinstance(fails, (int, float)):
        raise RuntimeError("Testdatei gibt keine Fehlerzahl zurueck")
    return int(fails)

def run_captured(name):
    lines = []
    try:
        fails = run_test(name, lambda text: lines.append(str(text)))
    except Exception as e:
        lines.append("  ABBRUCH: %s" % e)
        fails = 1
    return name, lines, fails

if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    names = sys.argv[1:] or ["scenarios"] + sorted(
        os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(tests, "test_*.lua")))
    bad = []
    with ProcessPoolExecutor(max_workers=min(len(names), os.cpu_count() or 1)) as pool:
        for name, lines, fails in pool.map(run_captured, names):
            print("== " + name)
            print("\n".join(lines))
            if fails:
                bad.append(name)
    print("Alles gut." if not bad else "FEHLER in: " + ", ".join(bad))
    sys.exit(1 if bad else 0)

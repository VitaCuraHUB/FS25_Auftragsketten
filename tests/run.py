# Runs the offline scenarios with a real Lua 5.1 (lupa) and fakes of the game API.
# Usage: C:\GameServer\tools\venv-lua\Scripts\python.exe -I tests\run.py
import os, re, sys
import lupa.lua51 as lupa

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
g = lua.globals()
g.realPrintFn = print

def run_file(path):
    with open(path, encoding="utf-8") as f:
        src = f.read()
    fn = lua.execute("return function(src, name) local f, err = loadstring(src, name) if not f then error(err) end return f end")(src, "@" + os.path.basename(path))
    return fn()

run_file(os.path.join(root, "tests", "stubs.lua"))
# German texts of the mod
with open(os.path.join(root, "l10n", "translation_de.xml"), encoding="utf-8") as f:
    for name, text in re.findall(r'<text name="([^"]+)" text="([^"]*)"', f.read()):
        g.g_i18n.texts[name] = text.replace("&quot;", '"')
modDesc = open(os.path.join(root, "modDesc.xml"), encoding="utf-8").read()
for src in re.findall(r'<sourceFile filename="([^"]+)"', modDesc):
    run_file(os.path.join(root, src.replace("/", os.sep)))
g.dofileFn = lambda name: run_file(os.path.join(root, "tests", name))
scenario = sys.argv[1] if len(sys.argv) > 1 else "scenarios"
fails = run_file(os.path.join(root, "tests", scenario + ".lua"))
sys.exit(1 if fails else 0)

"""Compile pydantic-core for Android from its PyPI source, against Chaquopy's Python: build_wheels.py arm64-v8a|x86_64
Needs uv, the Android NDK 28.2 and Rust with that target (rustup target add); the wheels land in $ET_TOOLS/wheels. Rust is
taken from $ET_TOOLS (rustup/ and cargo/) when it is there, else from the PATH. It builds the version that the pydantic pinned
in app/build.gradle asks for. Windows and Linux; .github/workflows/solo-release.yml runs it too."""
import hashlib, io, json, os, pathlib, re, subprocess, sys, tarfile, urllib.request, zipfile, shutil
WIN=os.name=="nt"; T=pathlib.Path(os.environ.get("ET_TOOLS") or ("C:/et-tools" if WIN else pathlib.Path.home()/"et-tools"))
SDK=pathlib.Path(os.environ.get("ANDROID_HOME") or pathlib.Path(os.environ["LOCALAPPDATA"])/"Android/Sdk")
NDK=SDK/"ndk/28.2.13676358/toolchains/llvm/prebuilt"/("windows-x86_64" if WIN else "linux-x86_64")/"bin"
CMD,EXE=(".cmd",".exe") if WIN else ("","")
assert NDK.is_dir(),f"no NDK 28.2 in {SDK}"
get=lambda u: urllib.request.urlopen(u,timeout=60).read()
pv=re.search(r"pydantic==([\d.]+)",(pathlib.Path(__file__).parents[1]/"app/build.gradle").read_text(encoding="utf-8"))[1]
pyd=json.loads(get(f"https://pypi.org/pypi/pydantic/{pv}/json"))
core=next(r.split("==")[1].split(";")[0].strip() for r in pyd["info"]["requires_dist"] if r.startswith("pydantic-core=="))
print("pydantic",pv,"needs pydantic-core",core,flush=True)
j=json.loads(get(f"https://pypi.org/pypi/pydantic-core/{core}/json")); s=next(u for u in j["urls"] if u["packagetype"]=="sdist")
raw=get(s["url"]); assert hashlib.sha256(raw).hexdigest()==s["digests"]["sha256"],"checksum"
src=T/"src"/f"pydantic_core-{core}"
if not src.exists(): tarfile.open(fileobj=io.BytesIO(raw)).extractall(T/"src",filter="data")
tag="3.13.16-0"
abi=sys.argv[1]; triple={"arm64-v8a":"aarch64-linux-android","x86_64":"x86_64-linux-android"}[abi]
tg=T/"src"/f"target-{abi}"
if not tg.exists():
    base=f"https://repo.maven.apache.org/maven2/com/chaquo/python/target/{tag}/target-{tag}-{abi}.zip"
    z=get(base); assert hashlib.sha1(z).hexdigest()==get(base+".sha1").decode().strip()[:40],"checksum"
    zipfile.ZipFile(io.BytesIO(z)).extractall(tg)
lib=next(tg.rglob("libpython3.13.so")).parent
if not list(lib.glob("_sysconfigdata*.py")):
    base=f"https://repo.maven.apache.org/maven2/com/chaquo/python/target/{tag}/target-{tag}-stdlib.zip"
    z=get(base); assert hashlib.sha1(z).hexdigest()==get(base+".sha1").decode().strip()[:40],"checksum"
    with zipfile.ZipFile(io.BytesIO(z)) as f:
        names=[n for n in f.namelist() if "_sysconfigdata" in n]; print("sysconfig files",names)
        want=[n for n in names if triple.split("-")[0] in n] or names
        (lib/pathlib.PurePosixPath(want[0]).name).write_bytes(f.read(want[0]))
print("libpython in",lib,flush=True)
K=triple.upper().replace("-","_"); env=dict(os.environ)
if (T/"cargo/bin").is_dir(): env.update(RUSTUP_HOME=str(T/"rustup"),CARGO_HOME=str(T/"cargo"),PATH=str(T/"cargo/bin")+os.pathsep+env["PATH"])
env.update(CARGO_TARGET_DIR=str(T/"src"/f"build-{abi}"),ANDROID_API_LEVEL="26",
 PYO3_CROSS_LIB_DIR=str(lib),PYO3_CROSS_PYTHON_VERSION="3.13",CARGO_BUILD_JOBS="8",
 **{f"CARGO_TARGET_{K}_LINKER":str(NDK/f"{triple}26-clang{CMD}"),f"CC_{triple.replace('-','_')}":str(NDK/f"{triple}26-clang{CMD}"),f"AR_{triple.replace('-','_')}":str(NDK/f"llvm-ar{EXE}"),
    f"CARGO_TARGET_{K}_RUSTFLAGS":f"-L {lib.as_posix()} -C link-arg=-Wl,-z,max-page-size=16384"})
py=subprocess.run(["uv","python","find","3.13"],capture_output=True,text=True).stdout.strip()
r=subprocess.run(["uv","tool","run","maturin@1.17.0","build","--release","--target",triple,"-i",py,"-o",str(T/"wheels")],cwd=src,env=env)
print("exit",r.returncode,[p.name for p in (T/"wheels").glob("*.whl")]); sys.exit(r.returncode)

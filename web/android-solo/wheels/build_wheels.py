"""Compile pydantic-core for Android from its PyPI source, against Chaquopy's Python: build_wheels.py arm64-v8a|x86_64
Needs uv, the Android NDK 28.2 and Rust with that target (rustup target add) in $ET_TOOLS (rustup/ and cargo/); the wheels land
in $ET_TOOLS/wheels. It builds the version that the pydantic pinned in app/build.gradle asks for."""
import hashlib, io, json, os, pathlib, re, subprocess, sys, tarfile, urllib.request, zipfile, shutil
T=pathlib.Path(os.environ.get("ET_TOOLS","C:/et-tools")); NDK=pathlib.Path(os.environ["LOCALAPPDATA"])/"Android/Sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/windows-x86_64/bin"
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
env.update(RUSTUP_HOME=str(T/"rustup"),CARGO_HOME=str(T/"cargo"),CARGO_TARGET_DIR=str(T/"src"/f"build-{abi}"),ANDROID_API_LEVEL="26",
 PYO3_CROSS_LIB_DIR=str(lib),PYO3_CROSS_PYTHON_VERSION="3.13",CARGO_BUILD_JOBS="8",
 **{f"CARGO_TARGET_{K}_LINKER":str(NDK/f"{triple}26-clang.cmd"),f"CC_{triple.replace('-','_')}":str(NDK/f"{triple}26-clang.cmd"),f"AR_{triple.replace('-','_')}":str(NDK/"llvm-ar.exe"),
    f"CARGO_TARGET_{K}_RUSTFLAGS":f"-L {lib.as_posix()} -C link-arg=-Wl,-z,max-page-size=16384"})
env["PATH"]=str(T/"cargo/bin")+os.pathsep+env["PATH"]
py=subprocess.run(["uv","python","find","3.13"],capture_output=True,text=True).stdout.strip()
r=subprocess.run(["uv","tool","run","maturin","build","--release","--target",triple,"-i",py,"-o",str(T/"wheels")],cwd=src,env=env)
print("exit",r.returncode,[p.name for p in (T/"wheels").glob("*.whl")]); sys.exit(r.returncode)

import os, shutil, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
here = os.path.dirname(os.path.abspath(__file__))
os.makedirs(out, exist_ok=True)
for name in os.listdir(os.path.join(here, 'notices')):
    shutil.copy(os.path.join(here, 'notices', name), os.path.join(out, name))
owners = {'com/fasterxml/jackson/core/': 'jackson-core', 'com/fasterxml/jackson/databind/': 'jackson-databind',
          'com/fasterxml/jackson/annotation/': 'jackson-annotations', 'org/jsoup/': 'jsoup'}
found = {}
with zipfile.ZipFile(src) as z:
    entries = z.infolist()
    for i, info in enumerate(entries):
        base = info.filename.rsplit('/', 1)[-1].split('.')[0].upper()
        if not info.filename.startswith('META-INF/') or base not in ('LICENSE', 'NOTICE'):
            continue
        following = next((e.filename for e in entries[i + 1:] if not e.filename.startswith('META-INF/') and not e.filename.endswith('/')), '')
        owner = next((name for prefix, name in owners.items() if following.startswith(prefix)), None)
        if owner:
            found[(owner, base)] = z.read(info)
missing = [(o, k) for o in owners.values() for k in ('LICENSE', 'NOTICE') if (o, k) not in found and not (o == 'jsoup' and k == 'NOTICE')]
if missing:
    sys.exit(f"licence files not found in the server JAR: {missing}")
with open(os.path.join(out, 'jsoup-LICENSE.txt'), 'wb') as f:
    f.write(found[('jsoup', 'LICENSE')])
with open(os.path.join(out, 'Apache-2.0.txt'), 'wb') as f:
    f.write(found[('jackson-core', 'LICENSE')])
for name in ('jackson-core', 'jackson-databind', 'jackson-annotations'):
    with open(os.path.join(out, f'{name}-NOTICE.txt'), 'wb') as f:
        f.write(found[(name, 'NOTICE')])
print("extension library notices in", out)

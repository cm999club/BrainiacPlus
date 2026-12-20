# icon.png

Icona della finestra e del launcher Linux. Generata da `Brand.markBytes`
(`lib/core/theme/brand.dart`) — non è un asset indipendente, è quel mark
incastonato in base64 decodificato e riquadrato su tela trasparente 512×512.

Se il brand cambia, rigenerarla così (richiede Pillow: `pip install pillow`):

```bash
python3 - <<'EOF'
import re, base64, io
from PIL import Image

content = open('lib/core/theme/brand.dart').read()
idx = content.index('_markB64 =')
tail = content[idx:]
chunk = tail[:tail.index(';')]
b64 = ''.join(re.findall(r"'([^']*)'", chunk))
img = Image.open(io.BytesIO(base64.b64decode(b64))).convert('RGBA')
w, h = img.size
size = max(w, h)
canvas = Image.new('RGBA', (size, size), (0, 0, 0, 0))
canvas.paste(img, ((size - w) // 2, (size - h) // 2), img)
canvas.save('linux/assets/icon.png')
EOF
```

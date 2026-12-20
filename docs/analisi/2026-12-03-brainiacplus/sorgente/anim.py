import re, sys, zipfile, shutil

src, dst = sys.argv[1], sys.argv[2]
zin = zipfile.ZipFile(src)
zout = zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED)

EPIC = ['<p14:vortex dir="r"/>', '<p14:ripple dir="center"/>', '<p14:honeycomb/>',
        '<p14:glitter dir="l" pattern="hexagon"/>', '<p14:prism isContent="1"/>',
        '<p14:flythrough dir="in" hasBounce="1"/>', '<p14:vortex dir="l"/>', '<p14:ripple dir="center"/>',
        '<p14:honeycomb/>']
epic_i = 0
MC = 'xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"'
P14 = 'xmlns:p14="http://schemas.microsoft.com/office/powerpoint/2010/main"'

def epic_transition(effect):
    return (f'<mc:AlternateContent {MC}><mc:Choice {P14} Requires="p14">'
            f'<p:transition spd="slow" p14:dur="2000">{effect}</p:transition></mc:Choice>'
            f'<mc:Fallback><p:transition spd="slow"><p:fade/></p:transition></mc:Fallback></mc:AlternateContent>')

PLAIN = '<p:transition spd="med"><p:fade/></p:transition>'

class Ids:
    def __init__(self): self.n = 4
    def __call__(self): self.n += 1; return self.n

def vis(ids, spid):
    return (f'<p:set><p:cBhvr><p:cTn id="{ids()}" dur="1" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn>'
            f'<p:tgtEl><p:spTgt spid="{spid}"/></p:tgtEl><p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr>'
            f'<p:to><p:strVal val="visible"/></p:to></p:set>')

def fade(ids, spid, dur):
    return (f'<p:animEffect transition="in" filter="fade"><p:cBhvr><p:cTn id="{ids()}" dur="{dur}"/>'
            f'<p:tgtEl><p:spTgt spid="{spid}"/></p:tgtEl></p:cBhvr></p:animEffect>')

def anim(ids, spid, attr, frm, to, dur):
    return (f'<p:anim calcmode="lin" valueType="num"><p:cBhvr><p:cTn id="{ids()}" dur="{dur}" fill="hold"/>'
            f'<p:tgtEl><p:spTgt spid="{spid}"/></p:tgtEl><p:attrNameLst><p:attrName>{attr}</p:attrName></p:attrNameLst></p:cBhvr>'
            f'<p:tavLst><p:tav tm="0"><p:val><p:strVal val="{frm}"/></p:val></p:tav>'
            f'<p:tav tm="100000"><p:val><p:strVal val="{to}"/></p:val></p:tav></p:tavLst></p:anim>')

def effect(ids, spid, kind, delay, first):
    node = "afterEffect" if first else "withEffect"
    cid = ids()
    if kind == "zoom":
        pid, cls, sub = 53, "entr", 16
        body = vis(ids, spid) + anim(ids, spid, "ppt_w", "0", "#ppt_w", 1400) + anim(ids, spid, "ppt_h", "0", "#ppt_h", 1400) + fade(ids, spid, 1400)
    elif kind == "flyleft":
        pid, cls, sub = 2, "entr", 8
        body = vis(ids, spid) + anim(ids, spid, "ppt_x", "0-#ppt_w/2", "#ppt_x", 900) + anim(ids, spid, "ppt_y", "#ppt_y", "#ppt_y", 900)
    elif kind == "flyup":
        pid, cls, sub = 2, "entr", 4
        body = vis(ids, spid) + anim(ids, spid, "ppt_x", "#ppt_x", "#ppt_x", 900) + anim(ids, spid, "ppt_y", "1+#ppt_h/2", "#ppt_y", 900)
    elif kind == "fade":
        pid, cls, sub = 10, "entr", 0
        body = vis(ids, spid) + fade(ids, spid, 1000)
    elif kind == "spin":
        pid, cls, sub = 8, "emph", 0
        body = (f'<p:animRot by="21600000"><p:cBhvr><p:cTn id="{ids()}" dur="1600" fill="hold" decel="100000"/>'
                f'<p:tgtEl><p:spTgt spid="{spid}"/></p:tgtEl><p:attrNameLst><p:attrName>r</p:attrName></p:attrNameLst></p:cBhvr></p:animRot>')
    return (f'<p:par><p:cTn id="{cid}" presetID="{pid}" presetClass="{cls}" presetSubtype="{sub}" fill="hold" nodeType="{node}">'
            f'<p:stCondLst><p:cond delay="{delay}"/></p:stCondLst><p:childTnLst>{body}</p:childTnLst></p:cTn></p:par>')

def timing(xml):
    def spid(name):
        m = re.search(r'<p:cNvPr id="(\d+)" name="' + name + '"', xml)
        return m.group(1) if m else None
    plan = [("anim_orb", "zoom", 0), ("anim_logo", "zoom", 200), ("anim_logo", "spin", 1500),
            ("anim_num", "flyleft", 400), ("anim_title", "flyup", 800), ("anim_sub", "fade", 1500)]
    ids = Ids()
    effs, first, text_ids = [], True, []
    for name, kind, delay in plan:
        sid = spid(name)
        if not sid: continue
        effs.append(effect(ids, sid, kind, delay, first)); first = False
        if name in ("anim_num", "anim_title", "anim_sub") and sid not in text_ids: text_ids.append(sid)
    if not effs: return ""
    bld = "".join(f'<p:bldP spid="{i}" grpId="0"/>' for i in text_ids)
    return ('<p:timing><p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot"><p:childTnLst>'
            '<p:seq concurrent="1" nextAc="seek"><p:cTn id="2" dur="indefinite" nodeType="mainSeq"><p:childTnLst>'
            '<p:par><p:cTn id="3" fill="hold"><p:stCondLst><p:cond delay="indefinite"/><p:cond evt="onBegin" delay="0"><p:tn val="2"/></p:cond></p:stCondLst><p:childTnLst>'
            '<p:par><p:cTn id="4" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>'
            + "".join(effs) +
            '</p:childTnLst></p:cTn></p:par></p:childTnLst></p:cTn></p:par>'
            '</p:childTnLst></p:cTn><p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst>'
            '<p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq>'
            '</p:childTnLst></p:cTn></p:par></p:tnLst>' + (f'<p:bldLst>{bld}</p:bldLst>' if bld else '') + '</p:timing>')

def slide_num(n):
    return int(re.search(r'slide(\d+)\.xml', n).group(1))

names = zin.namelist()
for n in [x for x in names if not x.endswith("/")]:
    data = zin.read(n)
    if re.fullmatch(r'ppt/slides/slide\d+\.xml', n):
        xml = data.decode("utf-8")
        assert "<p:transition" not in xml and "<p:timing" not in xml
        if 'name="anim_title"' in xml:
            tr = epic_transition(EPIC[epic_i % len(EPIC)]); epic_i += 1
            tm = timing(xml)
        else:
            tr, tm = PLAIN, ""
        xml = xml.replace("</p:sld>", tr + tm + "</p:sld>")
        data = xml.encode("utf-8")
    zout.writestr(zin.getinfo(n), data)
zout.close()
print("epic slides:", epic_i)

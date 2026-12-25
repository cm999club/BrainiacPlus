/// The files of the 3D flow (`creative.3d`, `creative.video`, spec 2026-12-24): Sculta makes
/// the shape, Blender dresses, lights, animates and renders it. Everything
/// here is ours: Sculta is GPL-3.0-or-later and only ever runs as a separate
/// program through `npx`, never as code inside the app or the project.
library;

/// The pinned npm package, one place for the recipe and the MCP entries.
const scultaPackage = 'sculta-3d@0.5.0';

/// The starting shape: a candle, a plate and a glass of water, so each of
/// the ten rendering settings has something to act on.
const scultaScene = r'''
# La forma: un pezzo per nome. Z in alto, metri di scena.
# Il nome in mat("...") sceglie la ricetta del materiale in regia/regia.py.
# Le regole della lingua: node flusso3d.mjs lingua

tavola = box(24, 24, 0.2, z0=-0.2) | mat("legno", color=(0.30, 0.15, 0.08), roughness=0.4)

piatto = revolve([(0,0), (0.80,0), (0.95,0.10), (0.92,0.12), (0.78,0.04), (0,0.04)], segs=96)
  | mat("metallo", color=(0.80, 0.52, 0.30), metallic=1, roughness=0.3)

candela = cyl(0.34, 1.10, segs=96, z0=0.04) | bevel(top_rim, 0.05, segs=4)
  | mat("cera", color=(0.93, 0.80, 0.62), roughness=0.5)
stoppino = cyl(0.018, 0.12, segs=12, z0=1.14) | mat("stoffa", color=(0.05, 0.04, 0.03), roughness=0.9)
fiamma = revolve([(0,0), (0.05,0.05), (0.065,0.12), (0.04,0.24), (0,0.36)], segs=32) | move(0, 0, 1.22)
  | mat("luce", color=(1, 0.72, 0.38), emissive=(1, 0.50, 0.16), emissive_strength=22) | intent("seated") | pivot("base")

# Un bicchiere d'acqua: il vetro e l'acqua servono alle caustiche.
bicchiere = cyl(0.36, 0.86, segs=96, z0=0) | cut(cyl(0.325, 0.90, segs=96, z0=0.06)) | move(1.45, -0.25, 0)
  | mat("vetro", color=(1, 1, 1), roughness=0.02, transmission=1)
acqua = cyl(0.324, 0.52, segs=96, z0=0.0605) | move(1.45, -0.25, 0)
  | mat("acqua", color=(0.92, 0.98, 1), roughness=0.01, transmission=1)
''';

/// Everything Sculta does not do. Runs inside Blender, 4.2 and later.
const scultaDirection = r'''
"""Regia: prende la scena di Sculta, la veste, la illumina, la anima e la rende.

La lancia flusso3d.mjs dentro Blender (dalla 4.2). Qui si cambia tutto quello
che Sculta non fa: materiali, luci, movimento, effetti, camera.
"""

import argparse
import json
import math
import os
import random
import sys
import time

import bpy
from mathutils import Vector

RADICE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ---------- cosa si gira ----------
FPS = 24
DURATA = 4.0  # secondi
FORMATO = (1080, 1920)  # larghezza, altezza
# Il primo fotogramma di ogni inquadratura dopo la prima, per esempio (48, 96).
STACCHI = ()

# Le dieci impostazioni da valutare in ogni resa: accesa o no, e perché.
IMPOSTAZIONI = {
    "rumore_procedurale": (True, "legno, cera e metallo non hanno tinte piatte"),
    "normal_mapping": (True, "venature e grana in rilievo, senza geometria"),
    "mappa_ruvidita": (True, "la lucentezza cambia da punto a punto"),
    "occlusione_ambientale": (True, "in Cycles viene dal calcolo della luce"),
    "ombra_morbida": (True, "una luce principale grande"),
    "subsurface": (True, "la cera lascia passare la luce"),
    "riflesso_planare": (True, "la tavola ha una vernice lucida"),
    "caustiche": (True, "la luce che il bicchiere raccoglie sul tavolo"),
    "controluce_fresnel": (True, "un filo di luce stacca i bordi dal fondo"),
    "nebbia_volumetrica": (True, "un velo attorno alla fiamma"),
}


def acceso(nome):
    return IMPOSTAZIONI[nome][0]


# ---------- attrezzi ----------
def sfuma(x):
    x = min(1, max(0, x))
    return x * x * (3 - 2 * x)


def mescola(a, b, k):
    return a + (b - a) * k


def oggetti(prefisso):
    """I pezzi di Sculta con quel nome (o che cominciano così)."""
    return [o for o in bpy.data.objects if o.name.startswith(prefisso)]


def guarda(o, bersaglio):
    d = Vector(bersaglio) - o.location
    o.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


def nodi(materiale):
    albero = materiale.node_tree
    return albero, next(n for n in albero.nodes if n.type == "BSDF_PRINCIPLED")


def trama(materiale, scala, rilievo, ruvidita, stira=(1, 1, 1), colori=None):
    """Rumore procedurale che fa colore, rilievo e mappa di ruvidità."""
    albero, bsdf = nodi(materiale)
    lega = albero.links.new
    coord = albero.nodes.new("ShaderNodeTexCoord")
    mappa = albero.nodes.new("ShaderNodeMapping")
    mappa.inputs["Scale"].default_value = stira
    grana = albero.nodes.new("ShaderNodeTexNoise")
    grana.inputs["Scale"].default_value = scala
    grana.inputs["Detail"].default_value = 8
    lega(coord.outputs["Object"], mappa.inputs["Vector"])
    lega(mappa.outputs["Vector"], grana.inputs["Vector"])
    if colori and acceso("rumore_procedurale"):
        rampa = albero.nodes.new("ShaderNodeValToRGB")
        for punto, posto, tinta in zip(rampa.color_ramp.elements, (0.3, 0.7), colori):
            punto.position = posto
            punto.color = (*tinta, 1)
        lega(grana.outputs[0], rampa.inputs[0])
        lega(rampa.outputs[0], bsdf.inputs["Base Color"])
    if acceso("normal_mapping"):
        bump = albero.nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = rilievo
        bump.inputs["Distance"].default_value = 0.02
        lega(grana.outputs[0], bump.inputs["Height"])
        lega(bump.outputs[0], bsdf.inputs["Normal"])
    if acceso("mappa_ruvidita"):
        macchie = albero.nodes.new("ShaderNodeTexNoise")
        macchie.inputs["Scale"].default_value = scala * 0.12
        macchie.inputs["Detail"].default_value = 6
        campo = albero.nodes.new("ShaderNodeMapRange")
        for chiave, valore in {
            "From Min": 0.3,
            "From Max": 0.7,
            "To Min": ruvidita * 0.6,
            "To Max": min(1, ruvidita * 1.4),
        }.items():
            campo.inputs[chiave].default_value = valore
        lega(mappa.outputs["Vector"], macchie.inputs["Vector"])
        lega(macchie.outputs[0], campo.inputs["Value"])
        lega(campo.outputs[0], bsdf.inputs["Roughness"])
    else:
        bsdf.inputs["Roughness"].default_value = ruvidita
    return bsdf


# ---------- materiali: li sceglie il nome dato in Sculta ----------
def legno(m):
    b = trama(m, 3, 0.4, 0.34, (1, 12, 1), ((0.022, 0.009, 0.005), (0.13, 0.055, 0.025)))
    if acceso("riflesso_planare"):
        b.inputs["Coat Weight"].default_value = 0.6
        b.inputs["Coat Roughness"].default_value = 0.12


def metallo(m):
    trama(m, 60, 0.05, 0.28)


def cera(m):
    b = trama(m, 6, 0.08, 0.45, colori=((0.80, 0.58, 0.36), (0.95, 0.80, 0.60)))
    if acceso("subsurface"):
        b.inputs["Subsurface Weight"].default_value = 0.8
        b.inputs["Subsurface Radius"].default_value = (0.30, 0.12, 0.05)
        b.inputs["Subsurface Scale"].default_value = 0.6


def carta(m):
    trama(m, 40, 0.3, 0.55)


def stoffa(m):
    b = trama(m, 120, 0.5, 0.85)
    b.inputs["Sheen Weight"].default_value = 0.4


def trasparente(indice):
    def vesti(m):
        _, b = nodi(m)
        b.inputs["Transmission Weight"].default_value = 1
        b.inputs["IOR"].default_value = indice

    return vesti


def luce(m):
    """Emissivo: colore e forza vengono da Sculta."""


RICETTE = {
    "legno": legno,
    "metallo": metallo,
    "cera": cera,
    "carta": carta,
    "stoffa": stoffa,
    "vetro": trasparente(1.45),
    "acqua": trasparente(1.33),
    "luce": luce,
}


def materiali():
    for m in list(bpy.data.materials):
        nome = m.name.split(".")[0]
        ricetta = RICETTE.get(nome) or RICETTE.get(nome.split("_")[0])
        if ricetta:
            ricetta(m)
        else:
            print(f"REGIA materiale senza ricetta, resta com'è: {m.name}")
    for o in bpy.data.objects:
        if o.type == "MESH":
            try:
                with bpy.context.temp_override(object=o, selected_editable_objects=[o]):
                    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(35))
            except RuntimeError as e:
                print(f"REGIA {o.name}: {e}")


# ---------- luci e aria ----------
def luce_area(nome, posto, bersaglio, watt, lato, colore):
    dati = bpy.data.lights.new(nome, "AREA")
    dati.energy, dati.size, dati.color = watt, lato, colore
    o = bpy.data.objects.new(nome, dati)
    bpy.context.collection.objects.link(o)
    o.location = posto
    guarda(o, bersaglio)
    # Sul tavolo si specchiano gli oggetti, non le lampade.
    o.visible_glossy = False
    return o


def luci():
    morbida = 1.6 if acceso("ombra_morbida") else 0.05
    principale = luce_area("principale", (3.4, 2.4, 3.8), (0.5, 0, 0.4), 260, morbida, (1, 0.78, 0.55))
    luce_area("riempi", (-4, -3, 3), (0, 0, 0.6), 40, 3, (0.40, 0.52, 1))
    if acceso("controluce_fresnel"):
        luce_area("controluce", (-2.4, 3.2, 2.6), (0, 0, 0.7), 170, 0.5, (1, 0.50, 0.32))
    dati = bpy.data.lights.new("fiamma_luce", "POINT")
    dati.color, dati.energy, dati.shadow_soft_size = (1, 0.52, 0.20), 30, 0.08
    fiamma = bpy.data.objects.new("fiamma_luce", dati)
    fiamma.location = (0, 0, 1.75)
    bpy.context.collection.objects.link(fiamma)

    if acceso("caustiche"):
        principale.data.cycles.is_caustics_light = True
        for nome in ("bicchiere", "acqua"):
            for o in oggetti(nome):
                o.cycles.is_caustics_caster = True
        for o in oggetti("tavola"):
            o.cycles.is_caustics_receiver = True

    mondo = bpy.data.worlds.new("mondo")
    bpy.context.scene.world = mondo
    mondo.use_nodes = True
    fondo = next(n for n in mondo.node_tree.nodes if n.type == "BACKGROUND")
    fondo.inputs["Color"].default_value = (0.008, 0.008, 0.022, 1)


def nebbia(centro, raggio, forza):
    """Un velo che svanisce verso i bordi: piccolo, perché costa tempo."""
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.5, location=centro)
    o = bpy.context.object
    o.name, o.scale = "nebbia", (raggio * 2,) * 3
    m = bpy.data.materials.new("nebbia")
    m.use_nodes = True
    albero = m.node_tree
    albero.nodes.clear()
    coord = albero.nodes.new("ShaderNodeTexCoord")
    distanza = albero.nodes.new("ShaderNodeVectorMath")
    distanza.operation = "LENGTH"
    campo = albero.nodes.new("ShaderNodeMapRange")
    campo.interpolation_type = "SMOOTHERSTEP"
    for chiave, valore in {"From Min": 0.0, "From Max": 0.5, "To Min": forza, "To Max": 0}.items():
        campo.inputs[chiave].default_value = valore
    volume = albero.nodes.new("ShaderNodeVolumePrincipled")
    uscita = albero.nodes.new("ShaderNodeOutputMaterial")
    albero.links.new(coord.outputs["Object"], distanza.inputs[0])
    albero.links.new(distanza.outputs["Value"], campo.inputs["Value"])
    albero.links.new(campo.outputs[0], volume.inputs["Density"])
    albero.links.new(volume.outputs[0], uscita.inputs["Volume"])
    o.data.materials.append(m)


# ---------- effetti: scintille vere, ognuna con la sua traiettoria ----------
def scintille(origine, quante, seme=7):
    caso = random.Random(seme)
    r = 0.008
    forma = bpy.data.meshes.new("scintilla")
    forma.from_pydata(
        [(r, 0, 0), (-r, 0, 0), (0, r, 0), (0, -r, 0), (0, 0, r), (0, 0, -r)],
        [],
        [(a, b, c) for a in (0, 1) for b in (2, 3) for c in (4, 5)],
    )
    m = bpy.data.materials.new("scintilla")
    m.use_nodes = True
    _, bsdf = nodi(m)
    bsdf.inputs["Emission Color"].default_value = (1, 0.42, 0.10, 1)
    bsdf.inputs["Emission Strength"].default_value = 16
    forma.materials.append(m)
    lista = []
    for _ in range(quante):
        o = bpy.data.objects.new("scintilla", forma)
        bpy.context.collection.objects.link(o)
        giro, spinta = caso.uniform(0, math.tau), caso.uniform(0.05, 0.35)
        moto = Vector((math.cos(giro) * spinta, math.sin(giro) * spinta, caso.uniform(0.5, 1.3)))
        lista.append((o, caso.uniform(-1, DURATA), moto, caso.uniform(0.8, 1.6), Vector(origine)))
    return lista


# ---------- movimento: ogni valore è una funzione del tempo ----------
def anima(scie):
    scena = bpy.context.scene
    camera = scena.camera
    fiamma = oggetti("fiamma")[0]
    base = fiamma.location.copy()
    lume = bpy.data.objects["fiamma_luce"]
    for f in range(-1, scena.frame_end + 2):
        t = f / FPS
        k = sfuma(t / DURATA)

        tremolio = 0.6 * math.sin(t * 13) + 0.4 * math.sin(t * 21.7 + 1)
        fiamma.scale = (1 - 0.05 * tremolio, 1 - 0.05 * tremolio, 1 + 0.10 * tremolio)
        fiamma.location = base
        fiamma.keyframe_insert("scale", frame=f)
        lume.data.energy = 30 * (1 + 0.12 * tremolio)
        lume.data.keyframe_insert("energy", frame=f)

        for o, nasce, moto, vita, origine in scie:
            eta = t - nasce
            viva = 0 < eta < vita
            ondeggia = Vector((0.05 * math.sin(eta * 6), 0.05 * math.cos(eta * 5), 0))
            o.location = origine + moto * eta + ondeggia if viva else (0, 0, -5)
            o.scale = [1 - eta / vita if viva else 0] * 3
            o.keyframe_insert("location", frame=f)
            o.keyframe_insert("scale", frame=f)

        giro = mescola(-1.75, -1.25, k)
        lontano = mescola(6.2, 4.9, k)
        mira = Vector((0.5, 0, 0.8))
        camera.location = mira + Vector((math.cos(giro) * lontano, math.sin(giro) * lontano, mescola(2.4, 1.5, k)))
        guarda(camera, mira)
        camera.data.dof.focus_distance = (camera.location - Vector((0, -0.3, 1))).length
        camera.keyframe_insert("location", frame=f)
        camera.keyframe_insert("rotation_euler", frame=f)
        camera.data.dof.keyframe_insert("focus_distance", frame=f)


def cinepresa():
    dati = bpy.data.cameras.new("camera")
    dati.lens, dati.sensor_fit = 50, "HORIZONTAL"
    dati.dof.use_dof, dati.dof.aperture_fstop = True, 0.8
    o = bpy.data.objects.new("camera", dati)
    bpy.context.collection.objects.link(o)
    bpy.context.scene.camera = o


# ---------- resa ----------
def scheda_video():
    """La prima scheda che Cycles sa usare, o None: allora il processore."""
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
    except KeyError:
        return None
    for tipo in ("OPTIX", "CUDA", "HIP", "METAL", "ONEAPI"):
        try:
            prefs.compute_device_type = tipo
        except TypeError:
            continue
        prefs.get_devices()
        trovate = [d for d in prefs.devices if d.type == tipo]
        if trovate:
            # La grafica integrata nel processore rallenta quella vera.
            integrata = ("Graphics", "Processor", "Ryzen")
            vere = [d for d in trovate if not any(n in d.name for n in integrata)]
            trovate = vere or trovate
            for d in prefs.devices:
                d.use = d in trovate
            return f"{tipo} · {trovate[0].name}"
    return None


def prepara_resa(scala, campioni, solo_cpu):
    scena = bpy.context.scene
    resa = scena.render
    scena.frame_start, scena.frame_end = 0, round(DURATA * FPS) - 1
    resa.fps = FPS
    resa.engine = "CYCLES"
    motore = None if solo_cpu else scheda_video()
    scena.cycles.device = "GPU" if motore else "CPU"
    scena.cycles.samples = campioni
    scena.cycles.use_adaptive_sampling = True
    scena.cycles.adaptive_threshold = 0.03
    scena.cycles.use_denoising = True
    scena.cycles.max_bounces = 8
    scena.cycles.volume_bounces = 0
    scena.cycles.sample_clamp_indirect = 6
    resa.use_persistent_data = True
    resa.use_motion_blur = True
    resa.motion_blur_shutter = 0.45
    resa.resolution_x, resa.resolution_y = FORMATO
    resa.resolution_percentage = scala
    resa.image_settings.file_format = "PNG"
    scena.view_settings.view_transform = "AgX"
    scena.view_settings.look = "AgX - Medium High Contrast"
    scena.view_settings.exposure = 0.5
    return motore or "processore"


def monta_scena(glb):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
    scena = bpy.context.scene
    scena.frame_end = round(DURATA * FPS) - 1
    materiali()
    luci()
    if acceso("nebbia_volumetrica"):
        nebbia((0, 0, 1.5), 1.4, 0.10)
    cinepresa()
    anima(scintille((0, 0, 1.5), 40))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--glb", required=True)
    p.add_argument("--fuori", required=True)
    p.add_argument("--scala", type=int, default=100)
    p.add_argument("--campioni", type=int, default=96)
    p.add_argument("--fotogramma", type=int, default=-1)
    p.add_argument("--blend", default="")
    p.add_argument("--cpu", action="store_true")
    a = p.parse_args(sys.argv[sys.argv.index("--") + 1 :])

    inizio = time.time()
    monta_scena(a.glb)
    motore = prepara_resa(a.scala, a.campioni, a.cpu)
    scena = bpy.context.scene
    ultimo = scena.frame_end
    print(f"REGIA pronta in {time.time() - inizio:.1f} s · {motore} · {ultimo + 1} fotogrammi", flush=True)
    if a.blend:
        bpy.ops.wm.save_as_mainfile(filepath=a.blend)

    if a.fotogramma >= 0:
        lavoro = [(min(a.fotogramma, ultimo), a.fuori)]
    else:
        os.makedirs(a.fuori, exist_ok=True)
        lavoro = [(f, os.path.join(a.fuori, f"{f:04d}.png")) for f in range(ultimo + 1)]
    tempi = []
    for f, destinazione in lavoro:
        # Un fotogramma già fatto resta: una resa interrotta riprende da lì.
        if a.fotogramma < 0 and os.path.exists(destinazione):
            continue
        # Allo stacco il mosso mescolerebbe due inquadrature in una striscia.
        scena.render.use_motion_blur = f not in STACCHI and f + 1 not in STACCHI
        scena.frame_set(f)
        parziale = destinazione + ".parziale.png"
        scena.render.filepath = parziale
        via = time.time()
        bpy.ops.render.render(write_still=True)
        os.replace(parziale, destinazione)
        tempi.append(time.time() - via)
        print(f"REGIA fotogramma {f + 1}/{ultimo + 1} · {tempi[-1]:.1f} s", flush=True)

    scheda = {
        "motore": motore,
        "scala": a.scala,
        "campioni": a.campioni,
        "secondi_per_fotogramma": round(sum(tempi) / len(tempi), 1) if tempi else None,
        "impostazioni": {k: {"usata": u, "perche": m} for k, (u, m) in IMPOSTAZIONI.items()},
    }
    with open(os.path.join(RADICE, "exports", "scheda-resa.json"), "w", encoding="utf-8") as f:
        json.dump(scheda, f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    # Senza questo Blender uscirebbe con 0 anche dopo un errore.
    try:
        main()
    except Exception:
        import traceback

        traceback.print_exc()
        sys.exit(1)
''';

/// Frames to MP4 with Blender alone, so ffmpeg is not needed.
const scultaAssemble = r'''
"""Mette in fila i fotogrammi e scrive l'MP4, col solo Blender."""

import os
import sys

import bpy

cartella, uscita, fps = sys.argv[sys.argv.index("--") + 1 :]


def main():
    nomi = sorted(n for n in os.listdir(cartella) if n[:-4].isdigit() and n.endswith(".png"))
    if not nomi:
        raise SystemExit("Nessun fotogramma da montare.")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scena = bpy.context.scene
    resa = scena.render
    misura = bpy.data.images.load(os.path.join(cartella, nomi[0])).size
    # H.264 vuole lati pari.
    resa.resolution_x, resa.resolution_y = misura[0] // 2 * 2, misura[1] // 2 * 2
    resa.resolution_percentage = 100
    resa.fps = int(fps)
    scena.frame_start, scena.frame_end = 1, len(nomi)
    # I PNG hanno già i colori finali: qui non si ritoccano.
    scena.view_settings.view_transform = "Standard"

    montaggio = scena.sequence_editor_create()
    strisce = montaggio.strips if hasattr(montaggio, "strips") else montaggio.sequences
    striscia = strisce.new_image("fotogrammi", os.path.join(cartella, nomi[0]), 1, 1)
    for nome in nomi[1:]:
        striscia.elements.append(nome)
    striscia.frame_final_duration = len(nomi)

    immagine = resa.image_settings
    if hasattr(immagine, "media_type"):  # Blender 5
        immagine.media_type = "VIDEO"
    immagine.file_format = "FFMPEG"
    resa.ffmpeg.format = "MPEG4"
    resa.ffmpeg.codec = "H264"
    resa.ffmpeg.constant_rate_factor = "HIGH"
    resa.ffmpeg.gopsize = 12
    resa.use_file_extension = False
    resa.filepath = uscita
    bpy.ops.render.render(animation=True)


try:
    main()
except Exception:
    import traceback

    traceback.print_exc()
    sys.exit(1)
''';

/// The commands, the same on Linux, macOS and Windows.
const _runner = r'''
// Il flusso 3D: Sculta fa la forma, Blender materiali, luce, movimento e resa.
// Uguale su Linux, macOS e Windows. `node flusso3d.mjs aiuto` elenca i comandi.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { accessSync, constants, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { delimiter, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const RADICE = dirname(fileURLToPath(import.meta.url));
const SCULTA = '@SCULTA@';
const FPS = 24; // lo stesso di regia/regia.py
const QUALITA = {
  bozza: { scala: 25, campioni: 24 },
  media: { scala: 50, campioni: 48 },
  finale: { scala: 100, campioni: 96 },
};
const FOTOGRAMMI = join(RADICE, 'build', 'fotogrammi');
const GLB = join(RADICE, 'build', 'scena.glb');

const AIUTO = `node flusso3d.mjs <comando>

  modella    Sculta controlla la forma e scrive build/scena.glb (secondi)
  prova      un fotogramma in exports/prova.png
  render     tutti i fotogrammi in build/fotogrammi (riprende da dove era)
  video      modella, render e exports/video.mp4
  blend      build/scena.blend, da aprire e ritoccare in Blender
  verifica   la forma è sana, e se Blender c'è
  lingua     le regole della lingua di Sculta

  --qualita bozza|media|finale   (di serie: bozza per prova, media per il resto)
  --fotogramma N                 quale fotogramma, con prova
  --cpu                          senza la scheda video (la usa già l'AI locale)`;

function ferma(messaggio) {
  console.error(messaggio);
  process.exit(1);
}

function lancia(programma, argomenti, opzioni = {}) {
  const r = spawnSync(programma, argomenti, { cwd: RADICE, stdio: 'inherit', ...opzioni });
  if (r.error) ferma(`${programma}: ${r.error.message}`);
  return r.status ?? 1;
}

/// npx dal file di npm accanto a node: su Windows npx è un .cmd, che node non
/// lancia senza una shell.
function sculta(...argomenti) {
  const casa = dirname(process.execPath);
  const npx = [
    join(casa, 'node_modules', 'npm', 'bin', 'npx-cli.js'),
    join(casa, '..', 'lib', 'node_modules', 'npm', 'bin', 'npx-cli.js'),
  ].find((p) => existsSync(p));
  const coda = ['-y', SCULTA, ...argomenti];
  if (npx) return lancia(process.execPath, [npx, ...coda]);
  // Solo argomenti scritti in questo file: niente da proteggere dalla shell.
  if (process.platform === 'win32') return lancia(['npx', ...coda].join(' '), [], { shell: true });
  return lancia('npx', coda);
}

function eseguibile(p) {
  try {
    accessSync(p, constants.X_OK);
    return statSync(p).isFile();
  } catch {
    return false;
  }
}

function trovaBlender() {
  const candidati = [];
  if (process.env.BLENDER_BIN) candidati.push(process.env.BLENDER_BIN);
  const nome = process.platform === 'win32' ? 'blender.exe' : 'blender';
  for (const d of (process.env.PATH ?? '').split(delimiter)) if (d) candidati.push(join(d, nome));
  if (process.platform === 'darwin') {
    candidati.push('/Applications/Blender.app/Contents/MacOS/Blender');
    if (process.env.HOME) candidati.push(join(process.env.HOME, 'Applications/Blender.app/Contents/MacOS/Blender'));
  } else if (process.platform === 'win32') {
    const base = join(process.env.ProgramFiles ?? 'C:\\Program Files', 'Blender Foundation');
    const versioni = existsSync(base) ? readdirSync(base) : [];
    versioni.sort((a, b) => b.localeCompare(a, undefined, { numeric: true }));
    for (const v of versioni) candidati.push(join(base, v, nome));
  } else {
    candidati.push('/snap/bin/blender', '/var/lib/flatpak/exports/bin/org.blender.Blender');
  }
  return candidati.find(eseguibile);
}

function blender(script, ...argomenti) {
  const programma = trovaBlender();
  if (!programma) {
    ferma('Blender non c\'è: installalo da https://www.blender.org/download/ (4.2 o più nuovo), o scrivi in BLENDER_BIN dov\'è.');
  }
  const esito = lancia(programma, ['--background', '--factory-startup', '--python-exit-code', '1', '--python', join(RADICE, 'regia', script), '--', ...argomenti]);
  if (esito !== 0) ferma(`Blender si è fermato (uscita ${esito}).`);
}

function modella() {
  for (const d of ['build', 'exports']) mkdirSync(join(RADICE, d), { recursive: true });
  const esito = sculta('eval', '--strict', '--critique', '--scene', '--out', 'build/scena.glb', '--render', 'exports/anteprima-modello.png', 'modelli/scena.sculta');
  if (esito !== 0) ferma('Sculta ha rifiutato la forma: la riga e il motivo sono qui sopra.');
}

/// I fotogrammi di un'altra versione della scena non si mescolano ai nuovi.
function preparaFotogrammi(q) {
  mkdirSync(FOTOGRAMMI, { recursive: true });
  const impronta = createHash('sha256').update(readFileSync(GLB)).update(readFileSync(join(RADICE, 'regia', 'regia.py'))).update(JSON.stringify(q)).digest('hex');
  const chiave = join(FOTOGRAMMI, 'versione.txt');
  if (existsSync(chiave) && readFileSync(chiave, 'utf8') === impronta) return;
  for (const f of readdirSync(FOTOGRAMMI)) if (/^\d{4}\.png/.test(f)) rmSync(join(FOTOGRAMMI, f));
  writeFileSync(chiave, impronta);
}

const [comando = 'aiuto', ...resto] = process.argv.slice(2);
const valore = (nome) => (resto.includes(nome) ? resto[resto.indexOf(nome) + 1] : undefined);
const cpu = resto.includes('--cpu') ? ['--cpu'] : [];
const scelta = valore('--qualita') ?? (comando === 'prova' ? 'bozza' : 'media');
const q = Object.hasOwn(QUALITA, scelta) ? QUALITA[scelta] : ferma(`Qualità sconosciuta: ${scelta}`);
const misure = ['--glb', GLB, '--scala', String(q.scala), '--campioni', String(q.campioni), ...cpu];

function render() {
  modella();
  preparaFotogrammi(q);
  blender('regia.py', ...misure, '--fuori', FOTOGRAMMI);
}

switch (comando) {
  case 'modella':
    modella();
    break;
  case 'prova': {
    const n = valore('--fotogramma') ?? '48';
    if (!/^\d+$/.test(n)) ferma('--fotogramma vuole un numero.');
    modella();
    blender('regia.py', ...misure, '--fotogramma', n, '--fuori', join(RADICE, 'exports', 'prova.png'));
    console.log('Fatto: exports/prova.png');
    break;
  }
  case 'render':
    render();
    break;
  case 'video':
    render();
    blender('monta.py', FOTOGRAMMI, join(RADICE, 'exports', 'video.mp4'), String(FPS));
    console.log('Fatto: exports/video.mp4');
    break;
  case 'blend':
    modella();
    blender('regia.py', ...misure, '--fotogramma', '0', '--fuori', join(RADICE, 'exports', 'prova.png'), '--blend', join(RADICE, 'build', 'scena.blend'));
    console.log('Fatto: build/scena.blend');
    break;
  case 'verifica': {
    modella();
    const b = trovaBlender();
    console.log(b ? `Blender: ${b}` : 'Blender non c\'è ancora: serve per prova, render e video.');
    break;
  }
  case 'lingua':
    process.exit(sculta('spec'));
    break;
  case 'aiuto':
    console.log(AIUTO);
    break;
  default:
    ferma(`Comando sconosciuto: ${comando}\n\n${AIUTO}`);
}
''';

/// The playbook the agent reads (`/3d` in the chat).
const scultaSkill = r'''
---
description: Il flusso 3D del progetto: Sculta per la forma, Blender per materiali, luce, movimento, effetti e resa.
when: fare un video, modellare, texturizzare, animare, aggiungere effetti o rendere in 3D
---
# Flusso 3D

Ognuno fa il suo mestiere: **Sculta la forma, Blender tutto il resto**. Sculta
non ha texture a immagine, né fotogrammi chiave, né effetti, né una resa
realistica: non chiederglieli.

1. **Forma**: `modelli/scena.sculta`, un pezzo per nome, `mat("nome")` su ogni
   pezzo. Dopo ogni modifica `node flusso3d.mjs modella`: pochi secondi, e un
   errore dice riga e motivo. Leggi anche gli avvisi `lint`: due pezzi che si
   compenetrano di solito sono una quota sbagliata. Guarda
   `exports/anteprima-modello.png`. La lingua: `node flusso3d.mjs lingua`.
2. **Materiali**: in `regia/regia.py` il nome dato in Sculta sceglie la
   ricetta (`RICETTE`). Un materiale nuovo = una funzione e una riga lì.
3. **Luce, movimento, effetti, camera**: le funzioni `luci`, `anima`,
   `scintille`, `nebbia`, `cinepresa`. Ogni valore animato è una funzione del
   tempo `t`, in secondi. Un pezzo che gira o si scala attorno a un punto suo
   vuole `| pivot("base")` in Sculta.
4. **Prova**: `node flusso3d.mjs prova --fotogramma 48`, poi apri
   `exports/prova.png` e guardalo. Prova i momenti che contano, non uno solo.
5. **Resa**: `node flusso3d.mjs video --qualita media`, e `finale` solo quando
   le prove vanno bene. Prima di lanciarla stima il tempo: secondi per
   fotogramma della prova × numero di fotogrammi. Interrotta, riprende.

La resa usa la scheda video, la stessa dell'AI locale: se la memoria non basta
aggiungi `--cpu`, o rendi quando il motore è fermo.

## Un film con più inquadrature

- La resa si fa **su questo computer**. Altrove si preparano le scene e le
  prove piccole.
- Un personaggio è un **modello 3D con lo scheletro** e movimenti suoi
  (respiro, peso, battito degli occhi), mai un'immagine scontornata spostata
  nella scena. Un `.glb` o `.blend` già fatto si importa in `monta_scena`.
- Ogni inquadratura è un tratto di `t` in `anima`. Scrivi in `STACCHI` il
  primo fotogramma di ognuna dopo la prima: lì il mosso si spegne.
- Prova un fotogramma per inquadratura, più i due attorno a ogni stacco.
- Al massimo tre lampi al secondo, per chi è fotosensibile.
- `exports/video.mp4` è muto: musica, voce e titoli si aggiungono dopo.

## Le dieci impostazioni di ogni resa

Passale tutte, ogni volta, in `IMPOSTAZIONI` (`regia/regia.py`): accesa o
spenta, col perché. Alla consegna di' quali hai usato e quali no.

1. **Rumore procedurale**: nessuna superficie piatta, colore e usura variano.
2. **Normal mapping**: il rilievo fine, senza geometria in più.
3. **Mappa di ruvidità**: la lucentezza cambia sulla stessa superficie.
4. **Occlusione ambientale**: scuro nei contatti; in Cycles c'è già.
5. **Ombra direzionale morbida**: una luce principale sola, grande.
6. **Subsurface scattering**: cera, pelle, carta sottile, neve.
7. **Riflesso planare**: tavoli, pavimenti, acqua.
8. **Caustiche**: solo con acqua o vetro in scena; costano tempo.
9. **Controluce di Fresnel**: un bordo chiaro stacca il soggetto dal fondo.
10. **Nebbia volumetrica**: un volume piccolo; uno grande raddoppia i tempi.
''';

/// [_runner] with the version it launches.
final scultaRunner = _runner.replaceFirst('@SCULTA@', scultaPackage);

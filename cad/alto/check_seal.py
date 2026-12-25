"""Leak paths, tolerance chains, lid bending and button stiffness of the Alto housing. Reads only, changes no part.

    python check_seal.py        prints the figures used in PROBEDRUCK.md, about a minute

Linear elastic estimates with textbook material data. They rank the risks, they do not prove a seal.
Requires numpy, scipy, trimesh, shapely, rtree, embreex, scikit-fem.
"""
from pathlib import Path
import numpy as np
import trimesh as tm
from scipy.sparse.linalg import splu
from shapely import contains_xy
from shapely.geometry import Polygon, box
from shapely.ops import unary_union
from skfem import (Basis, BilinearForm, ElementHexS2, ElementQuad2, ElementVector, FacetBasis, LinearForm, MeshHex,
                   MeshQuad, condense, solve)
from skfem.helpers import grad
from skfem.models.elasticity import lame_parameters, linear_elasticity

here = Path(__file__).resolve().parent
cad = here.parent
E_PA12, NU = 1800.0, 0.39       # MPa, JLC3DP PA12-HP data sheet value, usual Poisson ratio
SPLIT, SQUEEZE = 27.6, 0.2      # lid plane, 1.0 mm cord in a 0.8 mm groove
CORDS = {"70 Shore A": 5.5, "50 Shore A": 2.5, "40 Shore A": 1.5}  # Young's modulus, MPa


def plan(inset):
    return box(-7, -24, 7, 24).buffer(12 - inset, quad_segs=60)


def voids(mesh, axis, at):
    """Empty regions in a section, bounds in part coordinates."""
    normal = np.eye(3)[axis]
    flat = mesh.section_multiplane([0, 0, 0], normal, [at])[0]
    solid = unary_union(flat.polygons_full)
    empty = box(*solid.bounds).difference(solid)
    result = []
    for g in getattr(empty, "geoms", [empty]):
        c = np.array(g.exterior.coords)
        p = (flat.metadata["to_3D"] @ np.c_[c, np.zeros(len(c)), np.ones(len(c))].T).T[:, :3]
        result.append((g, p.min(0), p.max(0)))
    return result


def geometry():
    shell = tm.load_mesh(here / "body_shell_alto.stl")
    flap = tm.load_mesh(cad / "usb_flap.stl")
    regions = voids(shell, 2, SPLIT - 0.3)
    cavity = next(g for g, lo, hi in regions if abs(hi[0] - 14.5) < .05 and abs(lo[0] + 14.5) < .05)
    groove = next(g for g, lo, hi in regions if abs(hi[0] - 17.35) < .05 and abs(lo[0] + 17.35) < .05)
    pocket = next(g for g, lo, hi in regions if np.allclose(lo[:2], (7.65, 26.25), atol=.05))
    print(f"screw pocket: inside the gasket loop {Polygon(groove.exterior).contains(pocket)}, "
          f"wall to cavity {pocket.distance(cavity):.2f}, wall to groove {pocket.distance(groove):.2f} mm")
    drain = next((lo, hi) for _, lo, hi in voids(shell, 0, 6.52) if abs(lo[2] - 22.2) < .05 and lo[1] > 30)
    y = np.arange(30, 34.5, .05)
    wide = [np.ptp(flap.section([0, 1, 0], [0, v, 0]).vertices[:, 0][
        flap.section([0, 1, 0], [0, v, 0]).vertices[:, 2] > 17.5]) > 13.1 for v in y]
    lips = y[wide]
    outer = lips[lips > 32]
    print(f"USB drain opens the port wall at Y {drain[0][1]:.2f} to {drain[1][1]:.2f}, "
          f"outer lip sits at Y {outer.min():.2f} to {outer.max():.2f}")


def chains():
    """Nominal, worst case and root sum square. Printed parts: JLC3DP limits, bought parts: assumed."""
    rows = [
        ("cord squeeze", 0.20, (.3, .1)),                       # groove depth, cord
        ("boss to pocket floor", 0.25, (.3, .3)),               # boss length, pocket depth
        ("USB lip, per side", 0.125, (.15, .15)),               # port, flap
        ("light pipe in window, per side", 0.25, (.15, .1)),    # window, pipe
        ("light pipe to PLUS2", 0.25, (.3, .2, .2)),            # chamber depth, pipe, rear foam
        ("foam and PLUS2 in depth", 0.10, (.3, .2, .2)),        # chamber depth, two foam sheets
        ("hook overlap", 0.35, (.3, .3, .3)),                   # shell, clip, hook
    ]
    for name, nominal, t in rows:
        r = float(np.hypot.reduce(t))
        print(f"{name:32s}{nominal:6.3f}  worst {nominal - sum(t):+.2f} to {nominal + sum(t):+.2f}"
              f"  rss {nominal - r:+.2f} to {nominal + r:+.2f}")


def lid(h):
    """Flexibility of the lid at the cord and at its contact land, clamped only at the four screw bosses."""
    mesh = tm.load_mesh(here / "front_plate_left_alto.stl")
    flat = MeshQuad.init_tensor(np.linspace(-18.75, 18.75, round(37.5 / h) + 1), np.linspace(-36, 36, round(72 / h) + 1))
    c = flat.p[:, flat.t].mean(1)
    flat = flat.restrict(np.where(contains_xy(plan(0), c[0], c[1]))[0])
    p, n = flat.p.T, flat.p.shape[1]
    rays = np.column_stack([p * .985, np.full(n, 40.)])
    hits, ray, _ = mesh.ray.intersects_location(rays, np.tile([0, 0, -1.], (n, 1)))
    top = np.full(n, 28.4)
    np.maximum.at(top, ray, hits[:, 2])
    points = np.vstack([np.column_stack([p, SPLIT + (top - SPLIT) * k / 2]) for k in range(3)]).T
    cells = np.hstack([np.vstack([a[0], b[0], a[3], a[1], b[3], b[1], a[2], b[2]])
                       for a, b in ((flat.t + k * n, flat.t + (k + 1) * n) for k in range(2))])
    solid = MeshHex(points, cells)
    basis = Basis(solid, ElementVector(ElementHexS2()), intorder=4)
    x = basis.doflocs
    axis = [np.r_[basis.nodal_dofs[i], basis.edge_dofs[i]] for i in range(3)]
    low = [a[np.abs(x[2, a] - SPLIT) < 1e-6] for a in axis]
    boss = lambda a: np.min([np.hypot(x[0, a] - sx * 10.4, x[1, a] - sy * 29) for sx in (-1, 1) for sy in (-1, 1)], 0) <= 2.6
    free = np.setdiff1d(np.arange(basis.N), np.concatenate([a[boss(a)] for a in low]))
    k = linear_elasticity(*lame_parameters(1., NU)).assemble(basis).tocsc()
    line = plan(1.65 + 1.15 / 2).exterior
    cord = np.array([line.interpolate(i / 400, normalized=True).coords[0] for i in range(400)])
    at_cord = basis.probes(np.vstack([cord.T * .999, np.full(400, SPLIT + 1e-6)])).tocsr()[800:1200].toarray()
    under = FacetBasis(solid, basis.elem, facets=solid.facets_satisfying(lambda q: np.abs(q[2] - SPLIT) < 1e-6))

    @LinearForm
    def push(v, w):
        return v[2] * contains_xy(plan(2.2), w.x[0].ravel(), w.x[1].ravel()).reshape(w.x[0].shape)
    # The lid cannot sink into the shell next to the cord.
    seat = plan(.65).difference(plan(1.65)).union(plan(2.8).difference(box(-14.5, -26, 14.5, 26)))
    land = low[2][contains_xy(seat, x[0, low[2]], x[1, low[2]]) & ~boss(low[2])]
    loads = np.zeros((401 + len(land), basis.N))
    loads[:400], loads[400] = at_cord, push.assemble(under)
    loads[401 + np.arange(len(land)), land] = 1
    return loads[:, free] @ splu(k[free][:, free].tocsc()).solve(loads[:, free].T), line.length / 400


def lift(flex, step, e, cord, pressure=0., squeeze=SQUEEZE):
    """Largest lift at the cord. Cord force per length after Lindley: E d (1.25 c^1.5 + 50 c^6)."""
    u, n = np.zeros(len(flex)), len(flex)
    for _ in range(100):
        c = np.clip(squeeze - u[:400], 0, .5)
        sunk = 1e4 * (u[401:] < 0)
        f = np.r_[step * cord * (1.25 * c ** 1.5 + 50 * c ** 6), pressure, -sunk * u[401:]]
        df = np.r_[-step * cord * (1.875 * c ** .5 + 300 * c ** 5), 0, -sunk]
        du = np.linalg.solve(np.eye(n) - flex / e * df, flex / e @ f - u)
        u += du
        if np.abs(du[:400]).max() < 1e-5:
            return u[:400].max()
    raise RuntimeError("no convergence")


def button(t):
    """Force per mm at the pin, axisymmetric: 13 mm membrane, 3.6 mm pin, outer pad, wall held at 10 mm."""
    mesh = MeshQuad.init_tensor(np.arange(0, 10.01, .125), np.unique(np.r_[
        np.linspace(-5.1, -.3, 17), np.linspace(-.3, 0, 3), np.linspace(0, t, 7), np.linspace(t, t + .55, 4)]))
    r, z = mesh.p[:, mesh.t].mean(1)
    mesh = mesh.restrict(np.where(((z > 0) & (z < t)) | ((r < 1.8) & (z < 0)) | ((r < 2.7) & (z > t))
                                  | ((r > 6.5) & (z > -3.9) & (z < t)))[0])
    basis = Basis(mesh, ElementVector(ElementQuad2()))
    lam, mu = lame_parameters(E_PA12, NU)

    @BilinearForm
    def stiffness(u, v, w):
        a, b = ((grad(q)[0, 0], grad(q)[1, 1], q[0] / w.x[0], grad(q)[0, 1] + grad(q)[1, 0]) for q in (u, v))
        return w.x[0] * (lam * sum(a[:3]) * sum(b[:3]) + 2 * mu * sum(i * j for i, j in zip(a[:3], b[:3])) + mu * a[3] * b[3])
    outside = FacetBasis(mesh, basis.elem, facets=mesh.facets_satisfying(lambda q: np.abs(q[1] - t - .55) < 1e-6))
    load = LinearForm(lambda v, w: -w.x[0] * v[1] / (np.pi * 2.7 ** 2)).assemble(outside)
    held = basis.get_dofs(lambda q: np.abs(q[0] - 10) < 1e-6).all()
    centre = basis.get_dofs(lambda q: np.abs(q[0]) < 1e-6).all(["u^1"])
    u = solve(*condense(stiffness.assemble(basis), load, D=np.unique(np.r_[held, centre])))
    return -1 / u[basis.nodal_dofs[1, np.argmin(mesh.p[0] ** 2 + (mesh.p[1] + 5.1) ** 2)]]


if __name__ == "__main__":
    geometry()
    chains()
    for h in (2.5, 1.875):
        flex, step = lid(h)
        print(f"lid lift at the cord, mesh {h} mm, of {SQUEEZE} mm squeeze:")
        for name, e in CORDS.items():
            print(f"  {name}: {lift(flex, step, E_PA12, e):.2f}, lid at half stiffness {lift(flex, step, E_PA12 / 2, e):.2f}, "
                  f"20 kPa inside {lift(flex, step, E_PA12, e, .02):.2f}, 0.3 mm squeeze {lift(flex, step, E_PA12, e, 0, .3):.2f}")
    for t in (1.0, .7, .5):
        print(f"button membrane {t} mm: {button(t):.0f} N per mm")

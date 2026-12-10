made-up-stool-draco.glb: a made-up stool, two boxes compressed with Draco (decision 516). Nothing here comes from a
real retailer, service or model.

What it holds: one mesh, "Body", of two primitives, each a box of 12 triangles and 24 points (each face has its own
four corners) with NORMAL, POSITION and TEXCOORD_0, compressed with Edgebreaker, positions quantized to 14 bits,
normals to 10 and coordinates to 12. In each primitive's KHR_draco_mesh_compression, NORMAL is Draco attribute 0,
POSITION 1 and TEXCOORD_0 2. The seat runs from (-0.4, 0, -0.25) to (0.4, 0.45, 0.25) m and the back from
(-0.4, 0.45, -0.25) to (0.4, 0.9, -0.15) m, so the stool is 0.8 m wide, 0.9 m tall and 0.5 m deep. One material,
"MadeUpOak", has a base color and no texture. The file is 1,984 bytes, SHA-256
4a3e19b2b0cdc0e26d16b619d23b6a74e1ae0e1145fae58176c8dfc385a3d41b.

How it was made, in a scratch folder outside the repo (nothing from it is committed but the GLB):

1. Draco 1.5.9 checked out (`git clone --depth 1 --branch 1.5.9 https://github.com/google/draco.git draco-src`,
   commit 554628821c3448319d7d4ae48db170b8c63e1aaf) and built with its encoder:
   `cmake -S draco-src -B build -G Ninja -DCMAKE_BUILD_TYPE=Release`, then
   `cmake --build build --parallel 4 --target draco_encoder draco_decoder`.
2. make_boxes.cc, below, built against that library
   (`clang++ -std=c++17 -Idraco-src/src -Ibuild make_boxes.cc build/libdraco.a -o make_boxes`; `-I` and `-o` have no
   long form) and run as `./make_boxes seat.drc back.drc`: 24 points and 12 faces each, 219 and 223 bytes.
3. make_glb.py, below, run as `python3 -I make_glb.py seat.drc back.drc made-up-stool-draco.glb`.

---- make_boxes.cc ----
// Writes two made-up boxes as Draco meshes, for Drawing Room's test fixture (decision 516).
#include <cstdio>
#include <fstream>
#include "draco/compression/encode.h"
#include "draco/mesh/triangle_soup_mesh_builder.h"

using draco::GeometryAttribute;
using draco::Vector3f;

static void face_quad(draco::TriangleSoupMeshBuilder &b, int &face, int pos, int nor, int tex, Vector3f c[4], Vector3f n) {
  const float uv[4][2] = {{0, 0}, {1, 0}, {1, 1}, {0, 1}};
  const int tri[2][3] = {{0, 1, 2}, {0, 2, 3}};
  for (auto &t : tri) {
    b.SetAttributeValuesForFace(pos, draco::FaceIndex(face), c[t[0]].data(), c[t[1]].data(), c[t[2]].data());
    b.SetAttributeValuesForFace(nor, draco::FaceIndex(face), n.data(), n.data(), n.data());
    b.SetAttributeValuesForFace(tex, draco::FaceIndex(face), uv[t[0]], uv[t[1]], uv[t[2]]);
    face++;
  }
}

static int write_box(const char *path, Vector3f lo, Vector3f hi) {
  draco::TriangleSoupMeshBuilder b;
  b.Start(12);
  // NORMAL first, so its unique ID is 0 and POSITION's is 1, as in the files seen in the wild.
  const int nor = b.AddAttribute(GeometryAttribute::NORMAL, 3, draco::DT_FLOAT32);
  const int pos = b.AddAttribute(GeometryAttribute::POSITION, 3, draco::DT_FLOAT32);
  const int tex = b.AddAttribute(GeometryAttribute::TEX_COORD, 2, draco::DT_FLOAT32);
  auto P = [&](int x, int y, int z) { return Vector3f(x ? hi[0] : lo[0], y ? hi[1] : lo[1], z ? hi[2] : lo[2]); };
  int face = 0;
  { Vector3f c[4] = {P(1,0,1), P(1,0,0), P(1,1,0), P(1,1,1)}; face_quad(b, face, pos, nor, tex, c, Vector3f(1,0,0)); }
  { Vector3f c[4] = {P(0,0,0), P(0,0,1), P(0,1,1), P(0,1,0)}; face_quad(b, face, pos, nor, tex, c, Vector3f(-1,0,0)); }
  { Vector3f c[4] = {P(0,1,1), P(1,1,1), P(1,1,0), P(0,1,0)}; face_quad(b, face, pos, nor, tex, c, Vector3f(0,1,0)); }
  { Vector3f c[4] = {P(0,0,0), P(1,0,0), P(1,0,1), P(0,0,1)}; face_quad(b, face, pos, nor, tex, c, Vector3f(0,-1,0)); }
  { Vector3f c[4] = {P(0,0,1), P(1,0,1), P(1,1,1), P(0,1,1)}; face_quad(b, face, pos, nor, tex, c, Vector3f(0,0,1)); }
  { Vector3f c[4] = {P(1,0,0), P(0,0,0), P(0,1,0), P(1,1,0)}; face_quad(b, face, pos, nor, tex, c, Vector3f(0,0,-1)); }
  auto mesh = b.Finalize();
  draco::Encoder encoder;
  encoder.SetAttributeQuantization(GeometryAttribute::POSITION, 14);
  encoder.SetAttributeQuantization(GeometryAttribute::NORMAL, 10);
  encoder.SetAttributeQuantization(GeometryAttribute::TEX_COORD, 12);
  encoder.SetEncodingMethod(draco::MESH_EDGEBREAKER_ENCODING);
  draco::EncoderBuffer out;
  const draco::Status status = encoder.EncodeMeshToBuffer(*mesh, &out);
  if (!status.ok()) { std::fprintf(stderr, "%s\n", status.error_msg()); return 1; }
  std::ofstream(path, std::ios::binary).write(out.data(), out.size());
  std::printf("%s points %u faces %u bytes %zu\n", path, mesh->num_points(), mesh->num_faces(), out.size());
  return 0;
}

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  // A made-up stool: a seat block and a back panel, in meters.
  if (write_box(argv[1], Vector3f(-0.4f, 0.0f, -0.25f), Vector3f(0.4f, 0.45f, 0.25f))) return 1;
  return write_box(argv[2], Vector3f(-0.4f, 0.45f, -0.25f), Vector3f(0.4f, 0.9f, -0.15f));
}

---- make_glb.py ----
# Wraps the two Draco boxes in a GLB declaring KHR_draco_mesh_compression (decision 516).
import json, struct, sys
seat, back, out = sys.argv[1:4]
blobs = [open(seat, 'rb').read(), open(back, 'rb').read()]
binary = b''
views = []
for blob in blobs:
    while len(binary) % 4: binary += b'\0'
    views.append({"buffer": 0, "byteOffset": len(binary), "byteLength": len(blob)})
    binary += blob
while len(binary) % 4: binary += b'\0'
boxes = [((-0.4, 0.0, -0.25), (0.4, 0.45, 0.25)), ((-0.4, 0.45, -0.25), (0.4, 0.9, -0.15))]
accessors, primitives = [], []
for index, (low, high) in enumerate(boxes):
    base = len(accessors)
    accessors += [
        {"componentType": 5123, "count": 36, "type": "SCALAR"},
        {"componentType": 5126, "count": 24, "type": "VEC3"},
        {"componentType": 5126, "count": 24, "type": "VEC3", "min": list(low), "max": list(high)},
        {"componentType": 5126, "count": 24, "type": "VEC2"},
    ]
    primitives.append({
        "attributes": {"NORMAL": base + 1, "POSITION": base + 2, "TEXCOORD_0": base + 3},
        "indices": base, "material": 0, "mode": 4,
        "extensions": {"KHR_draco_mesh_compression": {
            "bufferView": index, "attributes": {"NORMAL": 0, "POSITION": 1, "TEXCOORD_0": 2}}},
    })
document = {
    "asset": {"version": "2.0", "generator": "Drawing Room made-up Draco fixture"},
    "extensionsUsed": ["KHR_draco_mesh_compression"],
    "extensionsRequired": ["KHR_draco_mesh_compression"],
    "scene": 0, "scenes": [{"nodes": [0]}],
    "nodes": [{"name": "MadeUpStool", "children": [1]}, {"name": "Body", "mesh": 0}],
    "meshes": [{"name": "Body", "primitives": primitives}],
    "materials": [{"name": "MadeUpOak", "pbrMetallicRoughness": {
        "baseColorFactor": [0.72, 0.55, 0.36, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.7}}],
    "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(binary)}],
}
text = json.dumps(document, sort_keys=True, separators=(',', ':')).encode()
while len(text) % 4: text += b' '
total = 12 + 8 + len(text) + 8 + len(binary)
with open(out, 'wb') as f:
    f.write(struct.pack('<III', 0x46546C67, 2, total))
    f.write(struct.pack('<II', len(text), 0x4E4F534A) + text)
    f.write(struct.pack('<II', len(binary), 0x004E4942) + binary)
print(out, total)

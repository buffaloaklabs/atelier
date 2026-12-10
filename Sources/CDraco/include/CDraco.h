// Drawing Room's own C interface to the vendored Draco decoder (decision 516). Not part of Draco: every function is
// `extern "C"`, takes and returns plain C types, catches every C++ exception, and reports each failure as a status and,
// for a decode, a sentence written into the caller's buffer.

#ifndef CDRACO_H_
#define CDRACO_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The most bytes one compressed buffer may hold: 64 MiB.
#define CDRACO_MAXIMUM_INPUT_BYTES 67108864
/// The most points or faces a decoded mesh may hold: 16,777,216 each.
#define CDRACO_MAXIMUM_ELEMENTS 16777216

/// A decoded Draco triangle mesh, owned by the caller until `cdraco_free`.
typedef struct cdraco_mesh cdraco_mesh;

/// Draco's own data types, by Draco's numbers: 1 int8, 2 uint8, 3 int16, 4 uint16, 5 int32, 6 uint32, 7 int64,
/// 8 uint64, 9 float32, 10 float64, 11 bool.
typedef struct cdraco_attribute_info {
    int32_t components;
    int32_t data_type;
    bool normalized;
} cdraco_attribute_info;

/// The vendored Draco's version, such as "1.5.9".
const char *cdraco_version(void);

/// Decodes `size` bytes at `data` as a Draco triangle mesh, its quantized attributes dequantized. Returns NULL on any
/// failure, with a sentence written into `error` (always terminated when `error_capacity` is at least 1).
cdraco_mesh *cdraco_decode(const uint8_t *data, size_t size, char *error, size_t error_capacity);

/// Frees a mesh; NULL is ignored.
void cdraco_free(cdraco_mesh *mesh);

uint32_t cdraco_point_count(const cdraco_mesh *mesh);
uint32_t cdraco_face_count(const cdraco_mesh *mesh);

/// Writes the faces' point indices, three a face, into `out`, which holds `capacity` values. Returns 0, or -1 when
/// `capacity` is too small or an index is out of range.
int cdraco_read_indices(const cdraco_mesh *mesh, uint32_t *out, size_t capacity);

/// Fills `info` for the attribute whose unique ID is `unique_id`. Returns 0, or -1 when the mesh has no such attribute.
int cdraco_attribute(const cdraco_mesh *mesh, uint32_t unique_id, cdraco_attribute_info *info);

/// Writes the attribute's value for every point, `components` floats a point, into `out`, which holds `capacity`
/// floats. Integer data Draco marks as normalized is read in [0, 1] (or about [-1, 1] when signed). Returns 0, or -1
/// when there is no such attribute, `capacity` is too small or a value cannot be read as a float.
int cdraco_read_attribute(const cdraco_mesh *mesh, uint32_t unique_id, float *out, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif  // CDRACO_H_

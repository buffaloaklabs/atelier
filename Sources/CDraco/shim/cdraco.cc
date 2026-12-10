// Drawing Room's own C interface to the vendored Draco decoder (decision 516). Not part of Draco.

#include "CDraco.h"

#include <cstdio>
#include <cstring>
#include <exception>
#include <memory>
#include <new>
#include <string>
#include <vector>

#include "draco/compression/decode.h"
#include "draco/core/draco_version.h"
#include "draco/mesh/mesh.h"

struct cdraco_mesh {
    std::unique_ptr<draco::Mesh> mesh;
};

namespace {

void write_error(char *error, size_t capacity, const std::string &message) {
    if (error == nullptr || capacity == 0) return;
    std::snprintf(error, capacity, "%s", message.c_str());
}

const draco::PointAttribute *attribute_with_id(const cdraco_mesh *mesh, uint32_t unique_id) {
    if (mesh == nullptr || !mesh->mesh) return nullptr;
    return mesh->mesh->GetAttributeByUniqueId(unique_id);
}

}  // namespace

extern "C" {

const char *cdraco_version(void) { return draco::kDracoVersion; }

cdraco_mesh *cdraco_decode(const uint8_t *data, size_t size, char *error, size_t error_capacity) {
    write_error(error, error_capacity, "");
    if (data == nullptr || size == 0) {
        write_error(error, error_capacity, "the compressed data is empty");
        return nullptr;
    }
    if (size > CDRACO_MAXIMUM_INPUT_BYTES) {
        write_error(error, error_capacity, "the compressed data is larger than 64 MiB");
        return nullptr;
    }
    try {
        draco::DecoderBuffer buffer;
        buffer.Init(reinterpret_cast<const char *>(data), size);
        auto type = draco::Decoder::GetEncodedGeometryType(&buffer);
        if (!type.ok()) {
            write_error(error, error_capacity, "the data is not Draco: " + type.status().error_msg_string());
            return nullptr;
        }
        if (type.value() != draco::TRIANGULAR_MESH) {
            write_error(error, error_capacity, "the data is a Draco point cloud, not a triangle mesh");
            return nullptr;
        }
        draco::Decoder decoder;
        auto decoded = decoder.DecodeMeshFromBuffer(&buffer);
        if (!decoded.ok()) {
            write_error(
                error, error_capacity, "Draco could not decode it: " + decoded.status().error_msg_string());
            return nullptr;
        }
        std::unique_ptr<draco::Mesh> mesh = std::move(decoded).value();
        if (!mesh) {
            write_error(error, error_capacity, "Draco decoded no mesh");
            return nullptr;
        }
        if (mesh->num_points() > CDRACO_MAXIMUM_ELEMENTS || mesh->num_faces() > CDRACO_MAXIMUM_ELEMENTS) {
            write_error(error, error_capacity, "the mesh has more than 16,777,216 points or faces");
            return nullptr;
        }
        auto *result = new cdraco_mesh;
        result->mesh = std::move(mesh);
        return result;
    } catch (const std::bad_alloc &) {
        write_error(error, error_capacity, "decoding it needed more memory than there is");
    } catch (const std::exception &exception) {
        write_error(error, error_capacity, std::string("Draco failed: ") + exception.what());
    } catch (...) {
        write_error(error, error_capacity, "Draco failed");
    }
    return nullptr;
}

void cdraco_free(cdraco_mesh *mesh) { delete mesh; }

uint32_t cdraco_point_count(const cdraco_mesh *mesh) {
    return mesh == nullptr || !mesh->mesh ? 0 : mesh->mesh->num_points();
}

uint32_t cdraco_face_count(const cdraco_mesh *mesh) {
    return mesh == nullptr || !mesh->mesh ? 0 : mesh->mesh->num_faces();
}

int cdraco_read_indices(const cdraco_mesh *mesh, uint32_t *out, size_t capacity) {
    if (mesh == nullptr || !mesh->mesh || out == nullptr) return -1;
    const draco::Mesh &decoded = *mesh->mesh;
    const size_t faces = decoded.num_faces();
    if (capacity / 3 < faces) return -1;
    const uint32_t points = decoded.num_points();
    for (draco::FaceIndex face(0); face < decoded.num_faces(); ++face) {
        const draco::Mesh::Face &corners = decoded.face(face);
        for (int corner = 0; corner < 3; ++corner) {
            const uint32_t index = corners[corner].value();
            if (index >= points) return -1;
            out[face.value() * 3 + corner] = index;
        }
    }
    return 0;
}

int cdraco_attribute(const cdraco_mesh *mesh, uint32_t unique_id, cdraco_attribute_info *info) {
    const draco::PointAttribute *attribute = attribute_with_id(mesh, unique_id);
    if (attribute == nullptr || info == nullptr) return -1;
    info->components = attribute->num_components();
    info->data_type = static_cast<int32_t>(attribute->data_type());
    info->normalized = attribute->normalized();
    return 0;
}

int cdraco_read_attribute(const cdraco_mesh *mesh, uint32_t unique_id, float *out, size_t capacity) {
    const draco::PointAttribute *attribute = attribute_with_id(mesh, unique_id);
    if (attribute == nullptr || out == nullptr) return -1;
    const int components = attribute->num_components();
    if (components < 1 || components > 16) return -1;
    const size_t points = mesh->mesh->num_points();
    if (capacity / static_cast<size_t>(components) < points) return -1;
    try {
        for (draco::PointIndex point(0); point < mesh->mesh->num_points(); ++point) {
            const draco::AttributeValueIndex value = attribute->mapped_index(point);
            if (value.value() >= attribute->size()) return -1;
            float *destination = out + static_cast<size_t>(point.value()) * components;
            if (!attribute->ConvertValue<float>(value, static_cast<int8_t>(components), destination)) return -1;
        }
    } catch (...) {
        return -1;
    }
    return 0;
}

}  // extern "C"

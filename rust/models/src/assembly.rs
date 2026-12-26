use crate::error::Error;
use crate::limits::Limits;
use crate::math::{self, Mat3, Mat4};
use crate::payload::{Clip, Joint, Lighting, Material, Mesh, Payload, Texture};
use crate::source::{Corner, MeshSource, Resources};
use crate::validate::validate;
use std::collections::HashMap;

pub struct Assembly<'a> {
    limits: Limits,
    resources: &'a dyn Resources,
    meshes: Vec<Mesh>,
    materials: Vec<Material>,
    textures: Vec<Texture>,
    material_indices: HashMap<String, i32>,
    texture_indices: HashMap<String, i32>,
    texture_bytes: usize,
    vertices: usize,
    triangles: usize,
}

impl<'a> Assembly<'a> {
    pub fn new(limits: Limits, resources: &'a dyn Resources) -> Assembly<'a> {
        Assembly {
            limits,
            resources,
            meshes: Vec::new(),
            materials: Vec::new(),
            textures: Vec::new(),
            material_indices: HashMap::new(),
            texture_indices: HashMap::new(),
            texture_bytes: 0,
            vertices: 0,
            triangles: 0,
        }
    }

    pub fn limits(&self) -> &Limits {
        &self.limits
    }

    pub fn resources(&self) -> &'a dyn Resources {
        self.resources
    }

    pub fn material(
        &mut self,
        key: &str,
        build: impl FnOnce(&mut Assembly<'a>) -> Result<Material, Error>,
    ) -> Result<i32, Error> {
        if let Some(index) = self.material_indices.get(key) {
            return Ok(*index);
        }
        if self.materials.len() >= self.limits.max_materials {
            return Err(Error::TooComplex);
        }
        let material = build(self)?;
        let index = self.materials.len() as i32;
        self.materials.push(material);
        self.material_indices.insert(key.to_owned(), index);
        Ok(index)
    }

    pub fn default_material(&mut self) -> Result<i32, Error> {
        self.material("", |_| {
            Ok(Material {
                color: [1.0, 1.0, 1.0, 1.0],
                metalness: 0.0,
                roughness: 0.9,
                texture: -1,
                lighting: Lighting::PhysicallyBased,
                double_sided: false,
            })
        })
    }

    pub fn texture(&mut self, key: &str, data: impl FnOnce() -> Option<Vec<u8>>) -> i32 {
        if let Some(index) = self.texture_indices.get(key) {
            return *index;
        }
        if self.texture_indices.len() >= self.limits.max_textures.saturating_mul(4) {
            return -1;
        }
        self.texture_indices.insert(key.to_owned(), -1);
        if self.textures.len() >= self.limits.max_textures {
            return -1;
        }
        let Some(data) = data() else { return -1 };
        let Some(texture) = self.resources.texture(&data, self.limits.max_texture_dimension) else {
            return -1;
        };
        let dimension = self.limits.max_texture_dimension;
        let expected = texture.width.checked_mul(texture.height).and_then(|pixels| pixels.checked_mul(4));
        let fits =
            texture.width >= 1 && texture.height >= 1 && texture.width <= dimension && texture.height <= dimension;
        let total = self.texture_bytes.checked_add(texture.pixels.len());
        match (fits, expected, total) {
            (true, Some(expected), Some(total))
                if expected == texture.pixels.len() && total <= self.limits.max_texture_bytes =>
            {
                let index = self.textures.len() as i32;
                self.texture_bytes = total;
                self.textures.push(texture);
                self.texture_indices.insert(key.to_owned(), index);
                index
            }
            _ => -1,
        }
    }

    pub fn add(
        &mut self,
        source: &MeshSource,
        corners: &[Corner],
        transform: &Mat4,
        material: i32,
    ) -> Result<(), Error> {
        let vertex_count = source.vertex_count();
        if vertex_count == 0 || corners.len() < 3 {
            return Ok(());
        }
        if corners.len() / 3 > self.limits.max_triangles - self.triangles {
            return Err(Error::TooComplex);
        }
        let position_bound = vertex_count.min(u32::MAX as usize) as u32;
        let normal_bound = (source.normals.len() / 3).min(u32::MAX as usize) as u32;
        let texcoord_bound = (source.texcoords.len() / 2).min(u32::MAX as usize) as u32;
        let whole = &corners[..corners.len() - corners.len() % 3];
        let with_normals = normal_bound > 0 && whole.iter().all(|corner| corner.normal < normal_bound);
        let with_texcoords = texcoord_bound > 0 && whole.iter().all(|corner| corner.texcoord < texcoord_bound);
        let shared = !corners.iter().any(|corner| {
            (with_normals && corner.normal != corner.position) || (with_texcoords && corner.texcoord != corner.position)
        });

        let (normal_matrix, mirrored) = math::normal_transform(transform);
        let skin = source
            .skin
            .as_ref()
            .filter(|skin| skin.indices.len() == vertex_count * 4 && skin.weights.len() == vertex_count * 4);
        let dense = shared && vertex_count <= corners.len().saturating_mul(4);
        let mut builder = MeshBuilder {
            source,
            skin,
            transform,
            normal_matrix,
            with_normals,
            with_texcoords,
            budget: self.limits.max_vertices - self.vertices,
            mesh: Mesh {
                positions: Vec::new(),
                normals: Vec::new(),
                texcoords: Vec::new(),
                indices: Vec::with_capacity(corners.len()),
                material,
                joint_indices: Vec::new(),
                joint_weights: Vec::new(),
            },
            used: 0,
        };
        let reserve = if dense { vertex_count } else { corners.len() }.min(builder.budget);
        builder.reserve(reserve);
        let mut remap = vec![-1i32; if dense { vertex_count } else { 0 }];
        let distinct = !dense && all_positions_distinct(corners, position_bound, vertex_count);
        let by_index = source.normals_unique && with_normals && !with_texcoords;
        let slots = (vertex_count.saturating_mul(2))
            .next_power_of_two()
            .min(corners.len().saturating_mul(2).next_power_of_two());
        let mut wide: Table<6> = Table::new(if dense || distinct || by_index { 64 } else { slots });
        let mut chain = Chain::new(if by_index && !dense && !distinct { vertex_count } else { 0 });
        let mut narrow: Table<2> = Table::new(if dense || distinct || !by_index { 64 } else { slots });

        for triangle in corners.as_chunks::<3>().0 {
            let (a, b, c) = (triangle[0].position, triangle[1].position, triangle[2].position);
            if a >= position_bound || b >= position_bound || c >= position_bound || a == b || b == c || a == c {
                continue;
            }
            for step in 0..3 {
                let corner = triangle[if mirrored { (3 - step) % 3 } else { step }];
                let index = if dense {
                    let slot = &mut remap[corner.position as usize];
                    if *slot < 0 {
                        *slot = builder.used as i32;
                    }
                    *slot as u32
                } else if distinct {
                    builder.used
                } else if by_index {
                    chain.index(corner.position, corner.normal, &mut narrow, builder.used)
                } else {
                    let mut key = [corner.position, 0, 0, 0, 0, 0];
                    if with_normals {
                        let at = corner.normal as usize * 3;
                        key[1] = source.normals[at].to_bits();
                        key[2] = source.normals[at + 1].to_bits();
                        key[3] = source.normals[at + 2].to_bits();
                    }
                    if with_texcoords {
                        let at = corner.texcoord as usize * 2;
                        key[4] = source.texcoords[at].to_bits();
                        key[5] = source.texcoords[at + 1].to_bits();
                    }
                    wide.index(key)
                };
                if index == builder.used {
                    builder.push(corner)?;
                }
                builder.mesh.indices.push(index);
            }
        }
        let MeshBuilder { mesh, used, .. } = builder;
        if mesh.indices.is_empty() {
            return Ok(());
        }
        if self.meshes.len() >= self.limits.max_meshes {
            return Err(Error::TooComplex);
        }
        self.vertices += used as usize;
        self.triangles += mesh.indices.len() / 3;
        self.meshes.push(mesh);
        Ok(())
    }

    pub fn finish(self, skeleton: Option<Vec<Joint>>, animations: Vec<Clip>) -> Result<Payload, Error> {
        if self.meshes.is_empty() {
            return Err(Error::EmptyModel);
        }
        let payload =
            Payload { meshes: self.meshes, materials: self.materials, textures: self.textures, skeleton, animations };
        validate(&payload, &self.limits)?;
        Ok(payload)
    }
}

struct MeshBuilder<'s> {
    source: &'s MeshSource,
    skin: Option<&'s crate::source::SkinWeights>,
    transform: &'s Mat4,
    normal_matrix: Mat3,
    with_normals: bool,
    with_texcoords: bool,
    budget: usize,
    mesh: Mesh,
    used: u32,
}

impl MeshBuilder<'_> {
    fn reserve(&mut self, vertices: usize) {
        self.mesh.positions.reserve(vertices * 3);
        if self.with_normals {
            self.mesh.normals.reserve(vertices * 3);
        }
        if self.with_texcoords {
            self.mesh.texcoords.reserve(vertices * 2);
        }
    }

    fn push(&mut self, corner: Corner) -> Result<(), Error> {
        self.used += 1;
        if self.used as usize > self.budget {
            return Err(Error::TooComplex);
        }
        let position = corner.position as usize * 3;
        let p = &self.source.positions[position..position + 3];
        let point = math::mul_vec4(self.transform, [p[0], p[1], p[2], 1.0]);
        if !(point[0].is_finite() && point[1].is_finite() && point[2].is_finite()) {
            return Err(Error::Malformed);
        }
        self.mesh.positions.extend_from_slice(&point[..3]);
        if self.with_normals {
            let at = corner.normal as usize * 3;
            let n = &self.source.normals[at..at + 3];
            let moved = math::mul_vec3(&self.normal_matrix, [n[0], n[1], n[2]]);
            self.mesh.normals.extend_from_slice(&math::direction(moved));
        }
        if self.with_texcoords {
            let at = corner.texcoord as usize * 2;
            for value in &self.source.texcoords[at..at + 2] {
                self.mesh.texcoords.push(if value.is_finite() { *value } else { 0.0 });
            }
        }
        if let Some(skin) = self.skin {
            let range = corner.position as usize * 4..corner.position as usize * 4 + 4;
            self.mesh.joint_indices.extend_from_slice(&skin.indices[range.clone()]);
            self.mesh.joint_weights.extend_from_slice(&skin.weights[range]);
        }
        Ok(())
    }
}

fn all_positions_distinct(corners: &[Corner], bound: u32, vertex_count: usize) -> bool {
    let mut seen = vec![0u64; vertex_count.div_ceil(64)];
    for triangle in corners.as_chunks::<3>().0 {
        let (a, b, c) = (triangle[0].position, triangle[1].position, triangle[2].position);
        if a >= bound || b >= bound || c >= bound || a == b || b == c || a == c {
            continue;
        }
        for position in [a, b, c] {
            let (word, bit) = (position as usize / 64, 1u64 << (position % 64));
            if seen[word] & bit != 0 {
                return false;
            }
            seen[word] |= bit;
        }
    }
    true
}

const CHAIN_LIMIT: usize = 16;

struct Chain {
    first: Vec<i32>,
    ids: Vec<u32>,
    next: Vec<i32>,
    overflow: Vec<u32>,
}

impl Chain {
    fn new(positions: usize) -> Chain {
        Chain { first: vec![-1; positions], ids: Vec::new(), next: Vec::new(), overflow: Vec::new() }
    }

    #[inline(always)]
    fn index(&mut self, position: u32, id: u32, overflow: &mut Table<2>, used: u32) -> u32 {
        let head = self.first[position as usize];
        if head < 0 {
            self.first[position as usize] = used as i32;
            self.ids.push(id);
            self.next.push(-1);
            return used;
        }
        let mut node = head as usize;
        let mut compared = 0;
        loop {
            if self.ids[node] == id {
                return node as u32;
            }
            compared += 1;
            let following = self.next[node];
            if following < 0 {
                break;
            }
            if compared >= CHAIN_LIMIT {
                break;
            }
            node = following as usize;
        }
        if compared < CHAIN_LIMIT {
            self.next[node] = used as i32;
            self.ids.push(id);
            self.next.push(-1);
            return used;
        }
        let known = overflow.keys.len();
        let slot = overflow.index([position, id]) as usize;
        if slot == known {
            self.overflow.push(used);
            self.ids.push(id);
            self.next.push(-1);
            return used;
        }
        self.overflow[slot]
    }
}

struct Table<const N: usize> {
    slots: Vec<u64>,
    keys: Vec<[u32; N]>,
}

impl<const N: usize> Table<N> {
    fn new(slots: usize) -> Table<N> {
        Table { slots: vec![u64::MAX; slots.max(64)], keys: Vec::new() }
    }

    #[inline(always)]
    fn hash(key: &[u32; N]) -> u64 {
        let mut state = 0x9e37_79b9_7f4a_7c15u64;
        for word in key {
            state = (state ^ u64::from(*word)).wrapping_mul(0xff51_afd7_ed55_8ccd);
            state ^= state >> 32;
        }
        state
    }

    #[inline(always)]
    fn index(&mut self, key: [u32; N]) -> u32 {
        if self.keys.len() * 2 >= self.slots.len() {
            self.grow();
        }
        let hash = Self::hash(&key);
        let mask = self.slots.len() - 1;
        let tag = hash >> 32;
        let mut place = hash as usize & mask;
        loop {
            let slot = self.slots[place];
            if slot == u64::MAX {
                self.slots[place] = tag << 32 | self.keys.len() as u64;
                self.keys.push(key);
                return self.keys.len() as u32 - 1;
            }
            if slot >> 32 == tag && self.keys[(slot & 0xffff_ffff) as usize] == key {
                return slot as u32;
            }
            place = (place + 1) & mask;
        }
    }

    fn grow(&mut self) {
        let size = self.slots.len() * 2;
        self.slots = vec![u64::MAX; size];
        for (index, key) in self.keys.iter().enumerate() {
            let hash = Self::hash(key);
            let mut place = hash as usize & (size - 1);
            while self.slots[place] != u64::MAX {
                place = (place + 1) & (size - 1);
            }
            self.slots[place] = (hash >> 32) << 32 | index as u64;
        }
    }
}

impl Assembly<'_> {
    pub(crate) fn add_unindexed(&mut self, mesh: Mesh) -> Result<(), Error> {
        let vertices = mesh.positions.len() / 3;
        if vertices < 3 {
            return Ok(());
        }
        if vertices / 3 > self.limits.max_triangles - self.triangles
            || vertices + self.vertices > self.limits.max_vertices
        {
            return Err(Error::TooComplex);
        }
        if self.meshes.len() >= self.limits.max_meshes {
            return Err(Error::TooComplex);
        }
        self.vertices += vertices;
        self.triangles += vertices / 3;
        self.meshes.push(mesh);
        Ok(())
    }
}

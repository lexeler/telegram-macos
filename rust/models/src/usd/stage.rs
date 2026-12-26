use super::files::{Files, resolve};
use super::layer::{IdMap, Layer, MAX_DEPTH, MAX_PATH_BYTES, Specifier};
use super::symbols::{EMPTY, Sym, Symbols};
use super::value::{Reference, Value};
use crate::Error;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

const MAX_NODES: usize = 100_000;
const MAX_OPINIONS: usize = 64;
const MAX_LAYERS: usize = 64;
const MAX_WORK: usize = 1 << 20;
const WORK_OF_A_FILE: usize = 256;

pub struct MapNode {
    from: Sym,
    to: Sym,
    len: usize,
    parent: Option<Rc<MapNode>>,
}

#[derive(Clone)]
pub struct Opinion {
    pub layer: u32,
    pub spec: u32,
    pub map: Option<Rc<MapNode>>,
}

pub struct Node {
    pub name: Sym,
    pub parent: u32,
    pub path_len: u32,
    pub type_name: Sym,
    pub specifier: Specifier,
    pub active: bool,
    pub opinions: std::ops::Range<usize>,
    pub children: Vec<u32>,
}

#[derive(Clone)]
pub struct Binding {
    pub path: Sym,
    pub overrides_descendants: bool,
}

pub struct Attribute<'s> {
    pub value: Option<&'s Rc<Value>>,
    pub samples: &'s [(f64, Rc<Value>)],
    pub interpolation: Option<Sym>,
    pub element_size: Option<usize>,
    pub type_name: Sym,
}

pub struct Stage<'a> {
    pub layers: Vec<Layer>,
    pub symbols: Symbols,
    pub files: Files<'a>,
    stacks: HashMap<u32, Vec<u32>>,
    layer_names: HashMap<String, u32>,
    names: Vec<String>,
    missing: HashSet<String>,
    pub nodes: Vec<Node>,
    opinions: Vec<Opinion>,
    node_paths: Option<HashMap<String, u32>>,
    uses: Option<IdMap<(u32, u32), u32>>,
    work: usize,
}

impl<'a> Stage<'a> {
    pub fn new(layer: Layer, name: String, symbols: Symbols, files: Files<'a>) -> Result<Stage<'a>, Error> {
        let mut stage = Stage {
            layers: vec![layer],
            symbols,
            files,
            stacks: HashMap::new(),
            layer_names: HashMap::from([(name.clone(), 0)]),
            names: vec![name],
            missing: HashSet::new(),
            nodes: vec![Node {
                name: EMPTY,
                parent: 0,
                path_len: 1,
                type_name: EMPTY,
                specifier: Specifier::Over,
                active: true,
                opinions: 0..0,
                children: Vec::new(),
            }],
            opinions: Vec::new(),
            node_paths: None,
            uses: None,
            work: 0,
        };
        let sites: Vec<Opinion> =
            stage.stack(0)?.into_iter().map(|layer| Opinion { layer, spec: 0, map: None }).collect();
        let mut count = 0;
        stage.compose(0, sites, 0, &mut count)?;
        Ok(stage)
    }

    pub fn metadata(&self, key: Sym) -> Option<&Rc<Value>> {
        self.layers[0].metadata.get(key)
    }

    pub fn layer_name(&self, layer: u32) -> Option<&str> {
        self.names.get(layer as usize).map(String::as_str)
    }

    pub fn opinions(&self, node: u32) -> &[Opinion] {
        &self.opinions[self.nodes[node as usize].opinions.clone()]
    }

    pub fn text(&self, symbol: Sym) -> &str {
        self.symbols.text(symbol)
    }

    fn compose(&mut self, node: u32, sites: Vec<Opinion>, depth: usize, count: &mut usize) -> Result<(), Error> {
        if depth >= MAX_DEPTH || *count >= MAX_NODES {
            return Err(Error::TooComplex);
        }
        *count += 1;
        let mut opinions: Vec<Opinion> = Vec::new();
        let mut selections: Vec<(Sym, Sym)> = Vec::new();
        for site in sites {
            self.expand(site, &mut opinions, &mut selections, 0)?;
        }
        let mut specifier = None;
        let mut active = None;
        let mut type_name = EMPTY;
        let active_key = self.symbols.known.active;
        for opinion in &opinions {
            let spec = &self.layers[opinion.layer as usize].prims[opinion.spec as usize];
            if type_name == EMPTY {
                type_name = spec.type_name;
            }
            if spec.specifier != Specifier::Over && specifier.is_none() {
                specifier = Some(spec.specifier);
            }
            if active.is_none() {
                active = spec.metadata.get(active_key).and_then(|value| flag(value, &self.symbols));
            }
        }
        let active = active.unwrap_or(true);
        let start = self.opinions.len();
        self.opinions.extend(opinions.iter().cloned());
        {
            let entry = &mut self.nodes[node as usize];
            entry.type_name = type_name;
            entry.specifier = specifier.unwrap_or(Specifier::Over);
            entry.active = active;
            entry.opinions = start..self.opinions.len();
        }
        if !active {
            return Ok(());
        }
        let mut names: Vec<Sym> = Vec::new();
        let single = opinions.len() == 1;
        let mut seen: IdMap<Sym, ()> = IdMap::default();
        for opinion in &opinions {
            let prims = &self.layers[opinion.layer as usize].prims;
            for &child in &prims[opinion.spec as usize].children {
                let name = prims[child as usize].name;
                if single || seen.insert(name, ()).is_none() {
                    names.push(name);
                }
            }
        }
        let parent_len = self.nodes[node as usize].path_len as usize;
        for name in names {
            let mut child_sites = Vec::new();
            for opinion in &opinions {
                if let Some(&child) = self.layers[opinion.layer as usize].child_index.get(&(opinion.spec, name)) {
                    child_sites.push(Opinion { layer: opinion.layer, spec: child, map: opinion.map.clone() });
                }
            }
            let name_len = self.symbols.text(name).len();
            let path_len = if parent_len == 1 { 1 + name_len } else { parent_len + 1 + name_len };
            if path_len > MAX_PATH_BYTES {
                return Err(Error::TooComplex);
            }
            let child = self.nodes.len() as u32;
            self.nodes.push(Node {
                name,
                parent: node,
                path_len: path_len as u32,
                type_name: EMPTY,
                specifier: Specifier::Over,
                active: true,
                opinions: 0..0,
                children: Vec::new(),
            });
            self.nodes[node as usize].children.push(child);
            self.compose(child, child_sites, depth + 1, count)?;
        }
        Ok(())
    }

    fn spend(&mut self, amount: usize) -> Result<(), Error> {
        self.work += amount;
        if self.work > MAX_WORK {
            return Err(Error::TooComplex);
        }
        Ok(())
    }

    fn expand(
        &mut self,
        site: Opinion,
        opinions: &mut Vec<Opinion>,
        selections: &mut Vec<(Sym, Sym)>,
        depth: usize,
    ) -> Result<(), Error> {
        if depth >= MAX_DEPTH {
            return Err(Error::TooComplex);
        }
        self.spend(1)?;
        if opinions.iter().any(|existing| existing.layer == site.layer && existing.spec == site.spec) {
            return Ok(());
        }
        if opinions.len() >= MAX_OPINIONS {
            return Err(Error::TooComplex);
        }
        opinions.push(site.clone());
        let known = &self.symbols.known;
        let (variants_key, inherits_key) = (known.variants, known.inherits);
        let arc_keys = [known.references, known.payload, known.specializes];
        let spec = &self.layers[site.layer as usize].prims[site.spec as usize];
        if let Some(value) = spec.metadata.get(variants_key)
            && let Value::Dictionary(entries) = &**value
        {
            let entries: Vec<(Sym, Option<Sym>)> =
                entries.iter().map(|(set, variant)| (*set, variant.text())).collect();
            self.spend(entries.len())?;
            for (set, variant) in entries {
                if !selections.iter().any(|entry| entry.0 == set)
                    && let Some(variant) = variant
                {
                    selections.push((set, variant));
                }
            }
        }
        let spec = &self.layers[site.layer as usize].prims[site.spec as usize];
        let inherits = references(spec.metadata.get(inherits_key).map(|value| &**value));
        for arc in inherits {
            self.follow(&arc, &site, opinions, selections, depth)?;
        }
        let spec = &self.layers[site.layer as usize].prims[site.spec as usize];
        let mut sets: Vec<(Sym, Vec<(Sym, u32)>)> = spec.variants.clone();
        sets.sort_by(|left, right| self.symbols.text(left.0).cmp(self.symbols.text(right.0)));
        for (set, names) in sets {
            let Some(&(_, variant)) = selections.iter().find(|entry| entry.0 == set) else { continue };
            let Some(&(_, index)) = names.iter().find(|entry| entry.0 == variant) else { continue };
            self.expand(
                Opinion { layer: site.layer, spec: index, map: site.map.clone() },
                opinions,
                selections,
                depth + 1,
            )?;
        }
        for key in arc_keys {
            let spec = &self.layers[site.layer as usize].prims[site.spec as usize];
            let arcs = references(spec.metadata.get(key).map(|value| &**value));
            for arc in arcs {
                self.follow(&arc, &site, opinions, selections, depth)?;
            }
        }
        Ok(())
    }

    fn follow(
        &mut self,
        arc: &Reference,
        site: &Opinion,
        opinions: &mut Vec<Opinion>,
        selections: &mut Vec<(Sym, Sym)>,
        depth: usize,
    ) -> Result<(), Error> {
        self.spend(1)?;
        let mut layer_index = site.layer;
        if arc.asset != EMPTY {
            let asset = self.symbols.text(arc.asset).to_string();
            let Some(index) = self.load(&asset, site.layer)? else { return Ok(()) };
            layer_index = index;
        }
        let mut path = self.symbols.text(arc.prim_path).to_string();
        if path.is_empty() {
            let layer = &self.layers[layer_index as usize];
            let default_prim = self.symbols.known.default_prim;
            if let Some(name) = layer.metadata.get(default_prim).and_then(|value| value.text()) {
                path = format!("/{}", self.symbols.text(name));
            } else if let Some(&first) = layer.prims[0].children.first() {
                path = layer.path(first, &self.symbols);
            }
        }
        let len = site.map.as_ref().map_or(0, |map| map.len);
        if len >= MAX_DEPTH {
            return Err(Error::TooComplex);
        }
        let to = self.layers[site.layer as usize].path(site.spec, &self.symbols);
        let map = Some(Rc::new(MapNode {
            from: self.symbols.intern(&path),
            to: self.symbols.intern(&to),
            len: len + 1,
            parent: site.map.clone(),
        }));
        for index in self.stack(layer_index)? {
            let Some(target) = self.layers[index as usize].prim_at(&path, &self.symbols) else { continue };
            if target == 0 {
                continue;
            }
            self.expand(Opinion { layer: index, spec: target, map: map.clone() }, opinions, selections, depth + 1)?;
        }
        Ok(())
    }

    fn stack(&mut self, index: u32) -> Result<Vec<u32>, Error> {
        if let Some(found) = self.stacks.get(&index) {
            return Ok(found.clone());
        }
        let mut result: Vec<u32> = Vec::new();
        let mut pending = vec![index];
        let sub_layers = self.symbols.known.sub_layers;
        while let Some(next) = pending.pop() {
            if result.contains(&next) {
                continue;
            }
            result.push(next);
            let assets: Vec<Sym> = match self.layers[next as usize].metadata.get(sub_layers).map(|value| &**value) {
                Some(Value::References(list)) => list.iter().map(|reference| reference.asset).collect(),
                Some(Value::Strings(names)) => names.clone(),
                _ => Vec::new(),
            };
            for asset in assets.iter().take(MAX_LAYERS).rev() {
                let text = self.symbols.text(*asset).to_string();
                if let Some(layer) = self.load(&text, next)? {
                    pending.push(layer);
                }
            }
        }
        self.stacks.insert(index, result.clone());
        Ok(result)
    }

    fn load(&mut self, asset: &str, from: u32) -> Result<Option<u32>, Error> {
        let Some(name) = resolve(asset, &self.names[from as usize]) else { return Ok(None) };
        if let Some(&index) = self.layer_names.get(&name) {
            return Ok(Some(index));
        }
        if self.layers.len() >= MAX_LAYERS {
            return Err(Error::TooComplex);
        }
        if self.missing.contains(&name) {
            return Ok(None);
        }
        self.spend(WORK_OF_A_FILE)?;
        let Some((layer, opened)) = self.files.referenced(&name, &mut self.symbols)? else {
            self.missing.insert(name);
            return Ok(None);
        };
        self.layers.push(layer);
        self.names.push(opened);
        let index = (self.layers.len() - 1) as u32;
        self.layer_names.insert(name, index);
        Ok(Some(index))
    }

    pub fn node_path(&self, node: u32) -> String {
        let mut parts = Vec::new();
        let mut index = node as usize;
        while index != 0 {
            parts.push(self.nodes[index].name);
            index = self.nodes[index].parent as usize;
        }
        let mut text = String::from("/");
        for &name in parts.iter().rev() {
            if text != "/" {
                text.push('/');
            }
            text.push_str(self.symbols.text(name));
        }
        text
    }

    pub fn node_at(&mut self, path: &str) -> Option<u32> {
        if self.node_paths.is_none() {
            let mut paths: Vec<String> = Vec::with_capacity(self.nodes.len());
            let mut map = HashMap::with_capacity(self.nodes.len());
            for (index, node) in self.nodes.iter().enumerate() {
                let text = if index == 0 {
                    "/".to_string()
                } else {
                    let parent = &paths[node.parent as usize];
                    let name = self.symbols.text(node.name);
                    if parent == "/" { format!("/{name}") } else { format!("{parent}/{name}") }
                };
                map.insert(text.clone(), index as u32);
                paths.push(text);
            }
            self.node_paths = Some(map);
        }
        self.node_paths.as_ref().and_then(|map| map.get(path).copied())
    }

    pub fn attribute(&self, node: u32, name: Sym) -> Option<Attribute<'_>> {
        let mut result =
            Attribute { value: None, samples: &[], interpolation: None, element_size: None, type_name: EMPTY };
        let mut found = false;
        for opinion in self.opinions(node) {
            let Some(property) = self.layers[opinion.layer as usize].prims[opinion.spec as usize].properties.get(name)
            else {
                continue;
            };
            if property.is_relationship {
                continue;
            }
            found = true;
            result.interpolation = result.interpolation.or(property.interpolation);
            result.element_size = result.element_size.or(property.element_size);
            if result.type_name == EMPTY {
                result.type_name = property.type_name;
            }
            if result.value.is_none() && result.samples.is_empty() {
                result.value = property.value.as_ref();
                result.samples = &property.samples;
            }
        }
        found.then_some(result)
    }

    pub fn value(&self, node: u32, name: Sym) -> Option<&Value> {
        let attribute = self.attribute(node, name)?;
        if let Some(value) = attribute.value {
            if matches!(**value, Value::None) {
                return None;
            }
            return Some(&**value);
        }
        attribute.samples.first().map(|sample| &*sample.1)
    }

    pub fn value_rc(&self, node: u32, name: Sym) -> Option<Rc<Value>> {
        let attribute = self.attribute(node, name)?;
        if let Some(value) = attribute.value {
            if matches!(**value, Value::None) {
                return None;
            }
            return Some(value.clone());
        }
        attribute.samples.first().map(|sample| sample.1.clone())
    }

    pub fn release_value(&mut self, node: u32, name: Sym) -> bool {
        if self.uses.is_none() {
            let mut uses: IdMap<(u32, u32), u32> = IdMap::default();
            for opinion in &self.opinions {
                *uses.entry((opinion.layer, opinion.spec)).or_insert(0) += 1;
            }
            self.uses = Some(uses);
        }
        for at in self.nodes[node as usize].opinions.clone() {
            let (layer, spec) = (self.opinions[at].layer, self.opinions[at].spec);
            let Some(property) = self.layers[layer as usize].prims[spec as usize].properties.get_mut(name) else {
                continue;
            };
            if property.is_relationship || (property.value.is_none() && property.samples.is_empty()) {
                continue;
            }
            let single = self.uses.as_ref().and_then(|uses| uses.get(&(layer, spec))) == Some(&1);
            if single && property.value.is_some() {
                property.value = None;
                return true;
            }
            return false;
        }
        false
    }

    pub fn value_named(&self, node: u32, name: &str) -> Option<&Value> {
        self.value(node, self.symbols.find(name)?)
    }

    pub fn size(&self, node: u32) -> usize {
        let mut total = 0usize;
        for opinion in self.opinions(node) {
            for (_, property) in self.layers[opinion.layer as usize].prims[opinion.spec as usize].properties.iter() {
                total += 1 + property.value.as_ref().map_or(0, |value| value.count());
                for sample in &property.samples {
                    total += 1 + sample.1.count();
                }
            }
        }
        total
    }

    pub fn targets(&mut self, node: u32, name: Sym) -> Vec<Sym> {
        for at in self.nodes[node as usize].opinions.clone() {
            let (layer, spec) = (self.opinions[at].layer as usize, self.opinions[at].spec as usize);
            let found =
                self.layers[layer].prims[spec].properties.get(name).and_then(|property| property.targets.clone());
            if let Some(targets) = found {
                let opinion = self.opinions[at].clone();
                return targets.into_iter().map(|target| self.mapped(&opinion, target)).collect();
            }
        }
        Vec::new()
    }

    pub fn material_binding(&mut self, node: u32, parent: Option<Binding>) -> Option<Binding> {
        if let Some(parent) = &parent
            && parent.overrides_descendants
        {
            return Some(parent.clone());
        }
        let key = self.symbols.known.material_binding;
        for at in self.nodes[node as usize].opinions.clone() {
            let (layer, spec) = (self.opinions[at].layer as usize, self.opinions[at].spec as usize);
            let Some(property) = self.layers[layer].prims[spec].properties.get(key) else { continue };
            let Some(first) = property.targets.as_ref().map(|targets| targets.first().copied()) else { continue };
            let overrides = property.overrides_descendants;
            return match first {
                Some(first) => {
                    let opinion = self.opinions[at].clone();
                    Some(Binding { path: self.mapped(&opinion, first), overrides_descendants: overrides })
                }
                None => parent,
            };
        }
        parent
    }

    pub fn property_names(&self, node: u32) -> Vec<Sym> {
        let mut names: Vec<Sym> = Vec::new();
        let mut seen = HashSet::new();
        for opinion in self.opinions(node) {
            for (name, _) in self.layers[opinion.layer as usize].prims[opinion.spec as usize].properties.iter() {
                if seen.insert(*name) {
                    names.push(*name);
                }
            }
        }
        names.sort_by(|left, right| self.symbols.text(*left).cmp(self.symbols.text(*right)));
        names
    }

    fn mapped(&mut self, opinion: &Opinion, path: Sym) -> Sym {
        if opinion.map.is_none() {
            return path;
        }
        let mut result = self.symbols.text(path).to_string();
        let mut entry = opinion.map.as_ref();
        while let Some(map) = entry {
            let from = self.symbols.text(map.from);
            if result == from {
                result = self.symbols.text(map.to).to_string();
            } else if result.starts_with(from) && result[from.len()..].starts_with('/') {
                result = format!("{}{}", self.symbols.text(map.to), &result[from.len()..]);
            }
            entry = map.parent.as_ref();
        }
        self.symbols.intern(&result)
    }
}

pub fn flag(value: &Value, symbols: &Symbols) -> Option<bool> {
    match value {
        Value::Bool(flag) => Some(*flag),
        Value::Number(number) => Some(*number != 0.0),
        Value::Str(text) => Some(symbols.text(*text) == "true"),
        _ => None,
    }
}

fn references(value: Option<&Value>) -> Vec<Reference> {
    match value {
        Some(Value::References(list)) => list.clone(),
        Some(Value::Asset(asset)) => vec![Reference { asset: *asset, prim_path: EMPTY }],
        Some(Value::Strings(paths)) => paths.iter().map(|&path| Reference { asset: EMPTY, prim_path: path }).collect(),
        _ => Vec::new(),
    }
}

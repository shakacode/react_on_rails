function collect(node, paths) {
  if (node.filteredModules || node.filteredChildren) throw new Error('Incomplete module stats');
  if (node.nameForCondition) paths.add(node.nameForCondition.replaceAll('\\', '/'));
  for (const child of node.modules ?? []) collect(child, paths);
}

export default function entryModules({ stats, entries }, name) {
  const { chunks } = stats.toJson({
    all: false,
    chunks: true,
    chunkModules: true,
    dependentModules: true,
    // Rspack marks modules folded into a concatenated parent as orphaned.
    orphanModules: true,
    nestedModules: true,
    runtimeModules: true,
  });
  // Use the report's entry-specific file lists. A runtime can serve unrelated entries.
  function pathsFor({ files }) {
    const paths = new Set();
    for (const file of files) {
      const chunk = chunks.find((item) => item.files.includes(file));
      if (!chunk?.modules) throw new Error(`Missing module stats for ${file} in ${name}`);
      collect(chunk, paths);
    }
    return paths;
  }
  const { initial, total } = entries[name];
  return { initial: pathsFor(initial), total: pathsFor(total) };
}

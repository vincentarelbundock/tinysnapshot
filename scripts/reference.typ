#set document(title: doc-title)
#metadata((title: doc-name, summary: doc-name + "() in tinysnapshot")) <website-metadata>

#heading(level: 1, doc-title)
#doc-signature

#for section in doc-sections {
  heading(level: 2, section.title)
  if section.kind == "params" {
    for param in section.items {
      terms.item(raw(param.names.join(", ")), param.body)
    }
  } else if section.kind == "examples" {
    section.items.map(example => example.code).join(parbreak())
  } else {
    section.body
  }
}

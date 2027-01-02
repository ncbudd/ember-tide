# Names of people in what Xcode prints about signing: a certificate is called after its owner.
s/((Apple|iPhone|iOS|Mac) (Development|Distribution|Developer)): [^("]*/\1: (name) /g
s/([Tt]eam) ("[^"]*"|“[^”]*”)/\1 (name)/g
s/(Created via API|O=|CN=)[^,"]*/\1/g

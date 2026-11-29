# Context
Idea: IDEA.txt (read first). Repo: ~/Dev/PeptideFace, private GitHub peptide-face.
iOS app: PeptideFace, bundle org.dicyaninlabs.peptideface, XcodeGen project.yml, SwiftUI, iOS 18+.
Folders: App/ (iOS code), docs/ (PDF concept doc). Agents touch only their folder.
Rules: builds only via ~/.claude/scripts/buildq -- <cmd>, max one build, private -derivedDataPath.
No simulators, no screenshots. No git stash/worktree.

## Face tuning (Nov 29)
- Harness binary: $LAB/facelab (built from tools/facelab/main.swift + App/Sources/FaceCore.swift). LAB=/private/tmp/claude-501/-Users-hunter-Dev-PeptideFace/42cf706c-1bd2-418b-9c48-94f54a224e50/scratchpad/lab
- Photos: tools/facelab/photos/{venezuelan,gambian,oldman,grayman,woman,man}.jpg
- Render: buildq -- $LAB/facelab <photo> <outdir> <name> <peptides.json> <id>  (writes <name>_<id>_w2/w4/w13/w26.jpg, _geo.json, _zones.png)
- Critic: python3 docs/validation/critic.py <photos> <outdir> <id>  (needs bpc-157 control renders in outdir; reads App/Resources/peptides.json)
- New peptides: collagen-lmw, matrixyl-3000, collagen-cream. PRD.md has the catalog.

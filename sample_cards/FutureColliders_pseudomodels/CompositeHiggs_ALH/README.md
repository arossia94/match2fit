# Composite Higgs, Accidentally Light Higgs (ALH) scenario — NOT VALIDATED

**Warning:** the input `sample_results/MatchingOutput_CompositeScenario.dat` comes from before the
fix of the SILH → Warsaw basis conversion (commit d8e74bc, "Fixed SILH basis conversion"). That
commit fixed the SILH scenario but deleted the ALH input instead of fixing it, so the ALH input may
carry the same bug. Do not use these cards for physics results until the input has been checked.

Model: Eq. 3.20 of arXiv:1905.03764 (Table 2 of arXiv:1603.03064). The cards are regenerated with
`utilities/generate_CompositeHiggs_cards.wls ALH`, which prints the same warning.

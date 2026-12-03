package com.storagenetwork2;

import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaTableIterator;
import zombie.Lua.LuaManager;
import zombie.characters.IsoGameCharacter;
import zombie.characters.IsoPlayer;
import zombie.characters.skills.PerkFactory;
import zombie.entity.components.crafting.BaseCraftingLogic;
import zombie.entity.components.crafting.recipe.CraftRecipeManager;
import zombie.entity.components.resources.ResourceType;
import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;
import zombie.scripting.ScriptManager;
import zombie.scripting.entity.components.crafting.CraftRecipe;
import zombie.scripting.entity.components.crafting.InputScript;
import zombie.scripting.entity.components.crafting.OutputScript;
import zombie.scripting.objects.CraftRecipeTag;
import zombie.scripting.objects.Item;

import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;

/**
 * Direct recipe & stock matcher for StorageNetwork2's built-in Terminal Crafting UI.
 * Queries vanilla/mod InHandCraft & AnySurfaceCraft recipes via CraftRecipeManager
 * and matches against BOTH real player/nearby containers and the entire StorageVault
 * (NORMAL + FRIDGE zones) with zero proxy ItemContainer and zero item count cap.
 */
public final class CraftEngine {

    private static final int MAX_BATCH_DISPLAY = 500;
    private static volatile List<CraftRecipe> cachedRecipes;

    private static final Map<String, Integer> VANILLA_CATEGORY_ORDER = buildVanillaCategoryOrder();

    private static Map<String, Integer> buildVanillaCategoryOrder() {
        String[] ordered = new String[] {
                "Carpentry", "Cooking", "Cookware", "Medical", "Tailoring",
                "Farming", "Fishing", "Outdoors", "Survival", "Electrical",
                "Metalworking", "Welding", "Blacksmithing", "Carving", "Knapping",
                "Masonry", "Pottery", "Glassmaking", "Assembly", "Repair",
                "Tools", "Blade", "Weaponry", "Armor", "Packing",
                "Barricades", "Furniture", "Wall Coverings", "Miscellaneous",
                "General", "Debug"
        };
        Map<String, Integer> map = new HashMap<>(ordered.length * 2);
        for (int i = 0; i < ordered.length; i++) {
            map.put(ordered[i].toLowerCase(Locale.ROOT), i);
        }
        return Collections.unmodifiableMap(map);
    }

    private CraftEngine() {
    }

    public static void invalidateCache() {
        cachedRecipes = null;
    }

    private static List<CraftRecipe> getHandcraftRecipes() {
        List<CraftRecipe> current = cachedRecipes;
        if (current != null) {
            return current;
        }
        List<CraftRecipe> queried = CraftRecipeManager.queryRecipes("InHandCraft;AnySurfaceCraft");
        List<CraftRecipe> filtered = new ArrayList<>();
        if (queried != null) {
            for (CraftRecipe r : queried) {
                if (r == null) continue;
                if (r.requiresSpecificWorkstation()) continue;
                if (r.isBuildableRecipe()) continue;
                if (r.hasTag(CraftRecipeTag.RIGHT_CLICK_ONLY)) continue;
                filtered.add(r);
            }
        }
        cachedRecipes = filtered;
        return filtered;
    }

    private static final class RealItemSlot {
        final InventoryItem item;
        final String fullType;
        final int containerIndex;
        boolean allocated;
        boolean dirty;
        int remainingUses;

        RealItemSlot(InventoryItem item, String fullType, int containerIndex) {
            this.item = item;
            this.fullType = fullType;
            this.containerIndex = containerIndex;
            reset();
        }

        void reset() {
            this.allocated = false;
            this.dirty = false;
            this.remainingUses = (item.getMaxUses() > 1) ? Math.max(0, item.getCurrentUses()) : 1;
        }
    }

    private static final class VaultBucketSlot {
        final StorageVault.VaultBucketView bucket;
        final boolean coolingActive;
        long remainingCount;
        int currentPartialUsesRemaining;
        boolean dirty;
        InventoryItem cachedSample;
        boolean sampleAttempted;

        VaultBucketSlot(StorageVault.VaultBucketView bucket, boolean coolingActive) {
            this.bucket = bucket;
            this.coolingActive = coolingActive;
            this.remainingCount = bucket.count;
            this.currentPartialUsesRemaining = 0;
            this.dirty = false;
        }

        void reset() {
            this.remainingCount = bucket.count;
            this.currentPartialUsesRemaining = 0;
            this.dirty = false;
        }

        InventoryItem getOrCreateSample() {
            if (sampleAttempted) {
                return cachedSample;
            }
            sampleAttempted = true;
            try {
                if (bucket.mode == StorageEntry.MODE_PURE_STACK) {
                    cachedSample = ItemClassifier.createPureItem(bucket.fullType);
                } else if (bucket.sampleBlob != null) {
                    boolean useFridgeFactor = (bucket.zoneId == StorageVault.ZONE_FRIDGE) && coolingActive;
                    cachedSample = ItemClassifier.deserializeSnapshot(bucket.sampleBlob, useFridgeFactor, false);
                }
            } catch (IOException ex) {
                System.err.println("[StorageNetwork2] CraftEngine sample error for " + bucket.fullType + ": " + ex.getMessage());
                cachedSample = null;
            }
            return cachedSample;
        }

        int getSampleMaxUses() {
            InventoryItem s = getOrCreateSample();
            return s != null ? Math.max(1, s.getMaxUses()) : 1;
        }

        int getSampleCurrentUses() {
            InventoryItem s = getOrCreateSample();
            if (s == null) return 1;
            return (s.getMaxUses() > 1) ? Math.max(0, s.getCurrentUses()) : 1;
        }
    }

    private static final class StockIndex {
        final Map<String, List<RealItemSlot>> realByType = new HashMap<>();
        final Map<String, List<VaultBucketSlot>> vaultByType = new HashMap<>();
        final List<RealItemSlot> allRealSlots = new ArrayList<>();
        final List<VaultBucketSlot> allVaultSlots = new ArrayList<>();
        final Set<String> availableTypes = new HashSet<>();

        final List<RealItemSlot> dirtyReal = new ArrayList<>();
        final List<VaultBucketSlot> dirtyVault = new ArrayList<>();

        static StockIndex build(KahluaTable realContainersTable, StorageVault vault, boolean coolingActive) {
            StockIndex idx = new StockIndex();

            if (realContainersTable != null) {
                KahluaTableIterator it = realContainersTable.iterator();
                int cIdx = 0;
                while (it.advance()) {
                    Object val = it.getValue();
                    if (!(val instanceof ItemContainer container)) {
                        cIdx++;
                        continue;
                    }
                    ArrayList<InventoryItem> items = container.getItems();
                    if (items == null) {
                        cIdx++;
                        continue;
                    }
                    for (int i = 0; i < items.size(); i++) {
                        InventoryItem item = items.get(i);
                        if (item == null) continue;
                        String ft = item.getFullType();
                        if (ft == null || ft.isEmpty()) continue;
                        RealItemSlot slot = new RealItemSlot(item, ft, cIdx);
                        idx.allRealSlots.add(slot);
                        idx.realByType.computeIfAbsent(ft, k -> new ArrayList<>()).add(slot);
                        idx.availableTypes.add(ft);
                    }
                    cIdx++;
                }
            }

            if (vault != null) {
                List<StorageVault.VaultBucketView> buckets = vault.snapshotAllBuckets();
                for (StorageVault.VaultBucketView b : buckets) {
                    if (b.count <= 0 || b.fullType == null || b.fullType.isEmpty()) continue;
                    VaultBucketSlot vSlot = new VaultBucketSlot(b, coolingActive);
                    idx.allVaultSlots.add(vSlot);
                    idx.vaultByType.computeIfAbsent(b.fullType, k -> new ArrayList<>()).add(vSlot);
                    idx.availableTypes.add(b.fullType);
                }
                // Sort vault buckets so NORMAL is prioritized before FRIDGE
                for (List<VaultBucketSlot> list : idx.vaultByType.values()) {
                    if (list.size() > 1) {
                        list.sort(Comparator.comparingInt(s -> s.bucket.zoneId));
                    }
                }
            }

            return idx;
        }

        void resetAllocations() {
            for (int i = 0; i < dirtyReal.size(); i++) {
                dirtyReal.get(i).reset();
            }
            for (int i = 0; i < dirtyVault.size(); i++) {
                dirtyVault.get(i).reset();
            }
            dirtyReal.clear();
            dirtyVault.clear();
        }

        void markDirty(RealItemSlot s) {
            if (!s.dirty) {
                s.dirty = true;
                dirtyReal.add(s);
            }
        }

        void markDirty(VaultBucketSlot s) {
            if (!s.dirty) {
                s.dirty = true;
                dirtyVault.add(s);
            }
        }
    }

    private static final class WithdrawReq {
        final int zoneId;
        final String zoneName;
        final String bucketKey;
        final String fullType;
        int count;
        boolean isKeep;

        WithdrawReq(int zoneId, String zoneName, String bucketKey, String fullType, int count, boolean isKeep) {
            this.zoneId = zoneId;
            this.zoneName = zoneName;
            this.bucketKey = bucketKey;
            this.fullType = fullType;
            this.count = count;
            this.isKeep = isKeep;
        }
    }

    private static final class InputEval {
        final InputScript script;
        final int ioIndex;
        final boolean isKeep;
        final boolean isItemResource;
        final boolean ignoredSubScript;
        final boolean isPartialUses;
        int needCount;
        int havePlayer;
        int haveNormal;
        int haveFridge;
        int matchedUnits;
        boolean satisfied;
        boolean hasExplicitPref;
        int candidateCount;
        String selectedFullType = "";
        String iconFullType = "";
        String displayLabel = "";
        final List<InventoryItem> keptRealItems = new ArrayList<>();
        final List<WithdrawReq> vaultWithdraws = new ArrayList<>();

        InputEval(CraftRecipe recipe, InputScript script) {
            this.script = script;
            this.ioIndex = (recipe != null) ? recipe.getIndexForIO(script) : -1;
            this.isKeep = script.isKeep();
            this.isItemResource = (script.getResourceType() == ResourceType.Item);
            this.ignoredSubScript = (!this.isItemResource && script.hasParentScript());
            this.isPartialUses = !script.isItemCount();
            this.needCount = Math.max(1, script.getIntAmount());
        }
    }

    private static final class CandidateInfo {
        final String fullType;
        final String displayName;
        int havePlayer;
        int haveNormal;
        int haveFridge;
        int haveTotal;
        boolean selected;

        CandidateInfo(String fullType, String displayName) {
            this.fullType = fullType;
            this.displayName = displayName;
        }
    }

    private static Map<Integer, String> parsePreferredTypes(KahluaTable tbl) {
        if (tbl == null) return Collections.emptyMap();
        Map<Integer, String> out = new HashMap<>();
        KahluaTableIterator it = tbl.iterator();
        while (it.advance()) {
            Object k = it.getKey();
            Object v = it.getValue();
            if (!(v instanceof String ft) || ft.isEmpty()) continue;
            int idx = -1;
            if (k instanceof Number num) {
                idx = num.intValue();
            } else if (k instanceof String ks) {
                try {
                    idx = Integer.parseInt(ks);
                } catch (NumberFormatException ignored) {
                }
            }
            if (idx >= 0) {
                out.put(idx, ft);
            }
        }
        return out;
    }

    private static final class RecipeEval {
        final CraftRecipe recipe;
        final String recipeName;
        final String displayName;
        final String category;
        final boolean learned;
        final boolean skillOk;
        final boolean favorite;
        final boolean allowBatch;
        final int timeVal;
        final String firstOutputFullType;
        boolean allInputsSatisfied;
        boolean craftable;
        int maxCrafts;
        int usesVaultItems;
        final List<InputEval> inputs = new ArrayList<>();

        RecipeEval(CraftRecipe recipe, IsoGameCharacter chr) {
            this.recipe = recipe;
            this.recipeName = safeStr(recipe.getName());
            String tName = recipe.getTranslationName();
            this.displayName = (tName != null && !tName.isEmpty()) ? tName : this.recipeName;
            String rawCat = recipe.getCategory();
            this.category = (rawCat != null && !rawCat.isEmpty()) ? rawCat : "General";
            this.learned = CraftRecipeManager.hasPlayerLearnedRecipe(recipe, chr);
            this.skillOk = recipe.characterHasRequiredSkills(chr);
            this.favorite = recipe.isFavourite(chr);
            this.allowBatch = recipe.isAllowBatchCraft();
            this.timeVal = recipe.getTime(chr);
            this.firstOutputFullType = resolveFirstOutputFullType(recipe);
        }
    }

    private static String safeStr(String s) {
        return s != null ? s : "";
    }

    private static String resolveFirstOutputFullType(CraftRecipe recipe) {
        ArrayList<OutputScript> outs = recipe.getOutputs();
        if (outs == null) return "";
        for (int i = 0; i < outs.size(); i++) {
            OutputScript out = outs.get(i);
            if (out == null || out.getResourceType() != ResourceType.Item) continue;
            ArrayList<Item> res = out.getPossibleResultItems();
            if (res != null && !res.isEmpty() && res.get(0) != null) {
                return safeStr(res.get(0).getFullName());
            }
        }
        return "";
    }

    private static List<String> getCandidateTypes(InputScript input, StockIndex stock, String preferredFullType) {
        if (preferredFullType != null && !preferredFullType.isEmpty()) {
            if (stock.availableTypes.contains(preferredFullType)) {
                return Collections.singletonList(preferredFullType);
            }
            return Collections.emptyList();
        }
        if (input.isAcceptsAnyItem()) {
            return new ArrayList<>(stock.availableTypes);
        }
        List<Item> possible = input.getPossibleInputItems();
        if (possible == null || possible.isEmpty()) {
            return Collections.emptyList();
        }
        List<String> matches = null;
        for (int i = 0; i < possible.size(); i++) {
            Item it = possible.get(i);
            if (it == null) continue;
            String ft = it.getFullName();
            if (ft != null && stock.availableTypes.contains(ft)) {
                if (matches == null) matches = new ArrayList<>(4);
                matches.add(ft);
            }
        }
        return matches != null ? matches : Collections.emptyList();
    }

    private static boolean isValidForInput(CraftRecipe recipe, InputScript input, InventoryItem item, IsoGameCharacter chr) {
        if (item == null) return false;
        try {
            if (!CraftRecipeManager.isItemValidForInputScript(input, item, chr)) {
                return false;
            }
            return recipe.OnTestItem(item, chr);
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static String resolveInputDisplayLabel(
            InputScript input,
            StockIndex stock,
            boolean detailMode,
            String activeFullType
    ) {
        List<Item> possible = input.getPossibleInputItems();
        if (possible == null || possible.isEmpty()) {
            return safeStr(input.getOriginalLine());
        }
        Item first = possible.get(0);
        String name = (first != null && first.getDisplayName() != null) ? first.getDisplayName() : safeStr(input.getOriginalLine());
        if (possible.size() > 1) {
            if (activeFullType != null && !activeFullType.isEmpty()) {
                for (int i = 0; i < possible.size(); i++) {
                    Item p = possible.get(i);
                    if (p != null && activeFullType.equals(p.getFullName())) {
                        name = p.getDisplayName() != null ? p.getDisplayName() : name;
                        break;
                    }
                }
            } else {
                // Prefer showing an item the player/vault actually owns when multiple tags match
                for (int i = 0; i < possible.size(); i++) {
                    Item p = possible.get(i);
                    if (p != null && stock.availableTypes.contains(p.getFullName())) {
                        name = p.getDisplayName() != null ? p.getDisplayName() : name;
                        break;
                    }
                }
            }
            if (detailMode) {
                return name + " (+" + (possible.size() - 1) + ")";
            }
        }
        return name;
    }

    private static String resolveInputIconType(InputScript input, StockIndex stock, String activeFullType) {
        if (activeFullType != null && !activeFullType.isEmpty()) {
            return activeFullType;
        }
        List<Item> possible = input.getPossibleInputItems();
        if (possible == null || possible.isEmpty()) {
            return "";
        }
        for (int i = 0; i < possible.size(); i++) {
            Item p = possible.get(i);
            if (p != null && stock.availableTypes.contains(p.getFullName())) {
                return safeStr(p.getFullName());
            }
        }
        return possible.get(0) != null ? safeStr(possible.get(0).getFullName()) : "";
    }

    private static List<CandidateInfo> collectCandidateDetails(
            CraftRecipe recipe,
            InputScript input,
            IsoGameCharacter chr,
            StockIndex stock,
            String activeFullType
    ) {
        List<Item> possible = input.getPossibleInputItems();
        if (possible == null || possible.size() <= 1) {
            return Collections.emptyList();
        }
        boolean partial = !input.isItemCount();
        List<CandidateInfo> list = new ArrayList<>(possible.size());
        Set<String> seen = new HashSet<>();

        for (int i = 0; i < possible.size(); i++) {
            Item def = possible.get(i);
            if (def == null) continue;
            String ft = def.getFullName();
            if (ft == null || ft.isEmpty() || !seen.add(ft)) continue;

            String dName = (def.getDisplayName() != null && !def.getDisplayName().isEmpty()) ? def.getDisplayName() : ft;
            CandidateInfo ci = new CandidateInfo(ft, dName);
            ci.selected = ft.equals(activeFullType);

            List<RealItemSlot> rList = stock.realByType.get(ft);
            if (rList != null) {
                for (int s = 0; s < rList.size(); s++) {
                    RealItemSlot slot = rList.get(s);
                    if (isValidForInput(recipe, input, slot.item, chr)) {
                        int units = (partial && slot.item.getMaxUses() > 1) ? Math.max(0, slot.item.getCurrentUses()) : 1;
                        ci.havePlayer += units;
                    }
                }
            }

            List<VaultBucketSlot> vList = stock.vaultByType.get(ft);
            if (vList != null) {
                for (int s = 0; s < vList.size(); s++) {
                    VaultBucketSlot slot = vList.get(s);
                    if (slot.bucket.count <= 0) continue;
                    InventoryItem sample = slot.getOrCreateSample();
                    if (isValidForInput(recipe, input, sample, chr)) {
                        int usesPerItem = (partial && slot.getSampleMaxUses() > 1) ? Math.max(1, slot.getSampleCurrentUses()) : 1;
                        int units = (int) Math.min(Integer.MAX_VALUE, slot.bucket.count * (long) usesPerItem);
                        if (slot.bucket.zoneId == StorageVault.ZONE_FRIDGE) {
                            ci.haveFridge += units;
                        } else {
                            ci.haveNormal += units;
                        }
                    }
                }
            }

            ci.haveTotal = ci.havePlayer + ci.haveNormal + ci.haveFridge;
            list.add(ci);
        }

        list.sort((a, b) -> {
            if (a.selected != b.selected) return a.selected ? -1 : 1;
            boolean aHas = a.haveTotal > 0;
            boolean bHas = b.haveTotal > 0;
            if (aHas != bHas) return aHas ? -1 : 1;
            return a.displayName.compareToIgnoreCase(b.displayName);
        });
        return list;
    }

    /**
     * Evaluates a single craft round (allocating needed items from realContainers first,
     * then Vault NORMAL, then Vault FRIDGE) without mutating actual containers or vaults.
     */
    private static boolean allocateOneRound(
            RecipeEval eval,
            IsoGameCharacter chr,
            StockIndex stock,
            boolean collectMetadata,
            boolean reuseKeepAlreadyAllocated,
            Map<Integer, String> preferredTypes
    ) {
        ArrayList<InputScript> inputs = eval.recipe.getInputs();
        if (inputs == null) {
            eval.allInputsSatisfied = true;
            return true;
        }

        boolean allMet = true;
        for (int i = 0; i < inputs.size(); i++) {
            InputScript input = inputs.get(i);
            if (input == null) continue;

            InputEval ie = collectMetadata ? new InputEval(eval.recipe, input) : null;
            if (collectMetadata) {
                eval.inputs.add(ie);
            }

            if (input.getResourceType() != ResourceType.Item) {
                if (input.hasParentScript()) {
                    if (ie != null) {
                        ie.satisfied = true;
                        ie.displayLabel = safeStr(input.getOriginalLine());
                    }
                    continue;
                }
                // Standalone fluid/energy resource is unsupported directly from StorageVault
                allMet = false;
                if (ie != null) {
                    ie.satisfied = false;
                    ie.displayLabel = safeStr(input.getOriginalLine());
                }
                continue;
            }

            int ioIndex = eval.recipe.getIndexForIO(input);
            String prefType = (preferredTypes != null) ? preferredTypes.get(ioIndex) : null;
            if (prefType != null && prefType.isEmpty()) {
                prefType = null;
            }

            if (ie != null) {
                List<Item> possible = input.getPossibleInputItems();
                ie.candidateCount = (possible != null) ? possible.size() : 0;
                ie.hasExplicitPref = (prefType != null);
            }

            if (reuseKeepAlreadyAllocated && input.isKeep()) {
                // Kept tools (mode:keep, with or without flags[ItemCount]) were already verified in round 1
                continue;
            }

            int baseNeed = Math.max(1, input.getIntAmount());
            boolean partial = !input.isItemCount();
            int neededLeft = baseNeed;
            int matchedUnits = 0;
            String firstMatchedType = null;

            List<String> candidateTypes = getCandidateTypes(input, stock, prefType);
            if (!candidateTypes.isEmpty()) {
                // 1) Real containers first (player inv -> bags -> nearby)
                for (int t = 0; t < candidateTypes.size() && (collectMetadata || neededLeft > 0); t++) {
                    String ft = candidateTypes.get(t);
                    List<RealItemSlot> rList = stock.realByType.get(ft);
                    if (rList == null) continue;

                    int typeNeed = resolveSpecificNeed(input, ft, baseNeed);
                    if (t == 0) {
                        neededLeft = Math.max(neededLeft, typeNeed);
                        if (ie != null) ie.needCount = Math.max(ie.needCount, typeNeed);
                    }

                    for (int s = 0; s < rList.size(); s++) {
                        RealItemSlot slot = rList.get(s);
                        if (slot.allocated) continue;
                        if (partial && slot.remainingUses <= 0) continue;
                        if (!isValidForInput(eval.recipe, input, slot.item, chr)) continue;

                        int availUnits = partial ? slot.remainingUses : 1;
                        if (collectMetadata && ie != null) {
                            ie.havePlayer += availUnits;
                        }
                        if (neededLeft <= 0) continue;

                        if (firstMatchedType == null) {
                            firstMatchedType = ft;
                        }
                        stock.markDirty(slot);
                        if (partial && slot.item.getMaxUses() > 1) {
                            int takeUses = Math.min(neededLeft, slot.remainingUses);
                            slot.remainingUses -= takeUses;
                            if (slot.remainingUses <= 0 || input.isKeep()) {
                                slot.allocated = true;
                            }
                            matchedUnits += takeUses;
                            neededLeft -= takeUses;
                        } else {
                            slot.allocated = true;
                            matchedUnits += 1;
                            neededLeft -= 1;
                        }
                        if (collectMetadata && ie != null && input.isKeep()) {
                            ie.keptRealItems.add(slot.item);
                        }
                    }
                }

                // 2) StorageVault buckets (NORMAL sorted before FRIDGE)
                for (int t = 0; t < candidateTypes.size() && (collectMetadata || neededLeft > 0); t++) {
                    String ft = candidateTypes.get(t);
                    List<VaultBucketSlot> vList = stock.vaultByType.get(ft);
                    if (vList == null) continue;

                    int typeNeed = resolveSpecificNeed(input, ft, baseNeed);
                    if (t == 0 && neededLeft == baseNeed && typeNeed > baseNeed) {
                        neededLeft = typeNeed;
                        if (ie != null) ie.needCount = Math.max(ie.needCount, typeNeed);
                    }

                    for (int s = 0; s < vList.size(); s++) {
                        VaultBucketSlot slot = vList.get(s);
                        if (slot.remainingCount <= 0 && slot.currentPartialUsesRemaining <= 0) continue;

                        InventoryItem sample = slot.getOrCreateSample();
                        if (!isValidForInput(eval.recipe, input, sample, chr)) continue;

                        int usesPerItem = (partial && slot.getSampleMaxUses() > 1) ? Math.max(1, slot.getSampleCurrentUses()) : 1;
                        long availUnitsLong = slot.remainingCount * (long) usesPerItem + slot.currentPartialUsesRemaining;
                        int availUnits = (int) Math.min(Integer.MAX_VALUE, availUnitsLong);

                        if (collectMetadata && ie != null) {
                            if (slot.bucket.zoneId == StorageVault.ZONE_FRIDGE) {
                                ie.haveFridge += availUnits;
                            } else {
                                ie.haveNormal += availUnits;
                            }
                        }
                        if (neededLeft <= 0) continue;

                        if (firstMatchedType == null) {
                            firstMatchedType = ft;
                        }
                        stock.markDirty(slot);
                        if (partial && usesPerItem > 1) {
                            int withdrawItems = 0;
                            while (neededLeft > 0 && (slot.currentPartialUsesRemaining > 0 || slot.remainingCount > 0)) {
                                if (slot.currentPartialUsesRemaining <= 0) {
                                    slot.remainingCount--;
                                    slot.currentPartialUsesRemaining = usesPerItem;
                                    withdrawItems++;
                                }
                                int takeUses = Math.min(neededLeft, slot.currentPartialUsesRemaining);
                                slot.currentPartialUsesRemaining -= takeUses;
                                matchedUnits += takeUses;
                                neededLeft -= takeUses;
                            }
                            if (withdrawItems > 0 && collectMetadata && ie != null) {
                                ie.vaultWithdraws.add(new WithdrawReq(
                                        slot.bucket.zoneId,
                                        slot.bucket.zoneName,
                                        slot.bucket.bucketKey,
                                        slot.bucket.fullType,
                                        withdrawItems,
                                        input.isKeep()
                                ));
                                eval.usesVaultItems += withdrawItems;
                            }
                        } else {
                            int takeItems = (int) Math.min(neededLeft, slot.remainingCount);
                            if (takeItems > 0) {
                                slot.remainingCount -= takeItems;
                                matchedUnits += takeItems;
                                neededLeft -= takeItems;
                                if (collectMetadata && ie != null) {
                                    ie.vaultWithdraws.add(new WithdrawReq(
                                            slot.bucket.zoneId,
                                            slot.bucket.zoneName,
                                            slot.bucket.bucketKey,
                                            slot.bucket.fullType,
                                            takeItems,
                                            input.isKeep()
                                    ));
                                    eval.usesVaultItems += takeItems;
                                }
                            }
                        }
                    }
                }
            }

            boolean inputOk = (neededLeft <= 0);
            if (!inputOk) {
                allMet = false;
            }
            if (ie != null) {
                ie.matchedUnits = matchedUnits;
                ie.satisfied = inputOk;
                String activeType = (prefType != null) ? prefType : firstMatchedType;
                ie.iconFullType = resolveInputIconType(input, stock, activeType);
                ie.selectedFullType = (activeType != null && !activeType.isEmpty()) ? activeType : ie.iconFullType;
                ie.displayLabel = resolveInputDisplayLabel(input, stock, true, ie.selectedFullType);
            }
        }

        if (collectMetadata) {
            eval.allInputsSatisfied = allMet;
            eval.craftable = eval.learned && eval.skillOk && allMet;
        }
        return allMet;
    }

    private static int resolveSpecificNeed(InputScript input, String fullType, int fallbackNeed) {
        try {
            int n = input.getIntAmount(fullType);
            return n > 0 ? n : fallbackNeed;
        } catch (Throwable ignored) {
            return fallbackNeed;
        }
    }

    private static RecipeEval evaluateRecipe(
            CraftRecipe recipe,
            IsoGameCharacter chr,
            StockIndex stock,
            boolean computeMaxBatch,
            Map<Integer, String> preferredTypes
    ) {
        RecipeEval eval = new RecipeEval(recipe, chr);
        stock.resetAllocations();
        allocateOneRound(eval, chr, stock, true, false, preferredTypes);

        if (eval.craftable) {
            if (!eval.allowBatch || !computeMaxBatch) {
                eval.maxCrafts = 1;
            } else {
                int rounds = 1;
                while (rounds < MAX_BATCH_DISPLAY) {
                    if (!allocateOneRound(eval, chr, stock, false, true, preferredTypes)) {
                        break;
                    }
                    rounds++;
                }
                eval.maxCrafts = rounds;
            }
        } else {
            eval.maxCrafts = 0;
        }

        stock.resetAllocations();
        return eval;
    }

    /**
     * Queries all InHandCraft & AnySurfaceCraft recipes matched against realContainers + StorageVault.
     */
    public static KahluaTable queryCraftRecipes(
            IsoGameCharacter chr,
            KahluaTable realContainersTable,
            StorageVault vault,
            boolean coolingActive,
            String searchText,
            String categoryFilter,
            boolean onlyCraftable
    ) {
        long startNs = System.nanoTime();
        KahluaTable root = LuaManager.platform.newTable();
        KahluaTable listTable = LuaManager.platform.newTable();
        KahluaTable catsTable = LuaManager.platform.newTable();
        root.rawset("recipes", listTable);
        root.rawset("categories", catsTable);

        if (chr == null) {
            root.rawset("totalCount", 0.0);
            root.rawset("craftableCount", 0.0);
            root.rawset("favoriteCount", 0.0);
            root.rawset("elapsedMs", 0.0);
            return root;
        }

        StockIndex stock = StockIndex.build(realContainersTable, vault, coolingActive);
        List<CraftRecipe> allRecipes = getHandcraftRecipes();

        String needle = (searchText != null) ? searchText.trim().toLowerCase(Locale.ROOT) : "";
        String catNeed = (categoryFilter != null && !categoryFilter.equals("ALL")) ? categoryFilter.trim() : "";
        boolean filterFavorites = "FAVOURITES".equalsIgnoreCase(catNeed);

        Map<String, Boolean> catIsVanilla = new LinkedHashMap<>();
        List<RecipeEval> matched = new ArrayList<>();
        int craftableTotal = 0;
        int favoriteTotal = 0;
        boolean showUnlearned = (chr instanceof IsoPlayer p && p.isBuildCheat());

        for (int i = 0; i < allRecipes.size(); i++) {
            CraftRecipe r = allRecipes.get(i);
            if (!showUnlearned && !CraftRecipeManager.hasPlayerLearnedRecipe(r, chr)) {
                continue;
            }
            RecipeEval eval = evaluateRecipe(r, chr, stock, false, Collections.emptyMap());
            boolean isVanillaCat = r.isVanilla() || VANILLA_CATEGORY_ORDER.containsKey(eval.category.toLowerCase(Locale.ROOT));
            catIsVanilla.merge(eval.category, isVanillaCat, (a, b) -> a || b);

            if (eval.craftable) {
                craftableTotal++;
            }
            if (eval.favorite) {
                favoriteTotal++;
            }
            if (onlyCraftable && !eval.craftable) {
                continue;
            }
            if (filterFavorites) {
                if (!eval.favorite) {
                    continue;
                }
            } else if (!catNeed.isEmpty() && !eval.category.equalsIgnoreCase(catNeed)) {
                continue;
            }
            if (!needle.isEmpty()) {
                boolean textHit = eval.displayName.toLowerCase(Locale.ROOT).contains(needle)
                        || eval.recipeName.toLowerCase(Locale.ROOT).contains(needle)
                        || eval.firstOutputFullType.toLowerCase(Locale.ROOT).contains(needle);
                if (!textHit) {
                    continue;
                }
            }
            matched.add(eval);
        }

        matched.sort((a, b) -> {
            if (a.craftable != b.craftable) {
                return a.craftable ? -1 : 1;
            }
            if (a.favorite != b.favorite) {
                return a.favorite ? -1 : 1;
            }
            return a.displayName.compareToIgnoreCase(b.displayName);
        });

        int idx = 1;
        for (int i = 0; i < matched.size(); i++) {
            RecipeEval e = matched.get(i);
            KahluaTable row = LuaManager.platform.newTable();
            row.rawset("recipeName", e.recipeName);
            row.rawset("displayName", e.displayName);
            row.rawset("category", e.category);
            row.rawset("timeVal", (double) e.timeVal);
            row.rawset("allowBatch", e.allowBatch);
            row.rawset("learned", e.learned);
            row.rawset("skillOk", e.skillOk);
            row.rawset("favorite", e.favorite);
            row.rawset("craftable", e.craftable);
            row.rawset("usesVault", e.usesVaultItems > 0);
            row.rawset("firstOutputFullType", e.firstOutputFullType);
            listTable.rawset(idx++, row);
        }

        List<String> sortedCats = new ArrayList<>(catIsVanilla.keySet());
        sortedCats.sort((c1, c2) -> {
            boolean v1 = Boolean.TRUE.equals(catIsVanilla.get(c1));
            boolean v2 = Boolean.TRUE.equals(catIsVanilla.get(c2));
            if (v1 != v2) {
                return v1 ? -1 : 1;
            }
            if (v1) {
                Integer o1 = VANILLA_CATEGORY_ORDER.get(c1.toLowerCase(Locale.ROOT));
                Integer o2 = VANILLA_CATEGORY_ORDER.get(c2.toLowerCase(Locale.ROOT));
                if (o1 != null && o2 != null) {
                    return Integer.compare(o1, o2);
                }
                if (o1 != null) return -1;
                if (o2 != null) return 1;
            }
            return c1.compareToIgnoreCase(c2);
        });

        int cIdx = 1;
        for (String c : sortedCats) {
            catsTable.rawset(cIdx++, c);
        }

        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
        root.rawset("totalCount", (double) matched.size());
        root.rawset("craftableCount", (double) craftableTotal);
        root.rawset("favoriteCount", (double) favoriteTotal);
        root.rawset("elapsedMs", Math.round(elapsedMs * 100.0) / 100.0);
        return root;
    }

    /**
     * Toggles the vanilla favourite ModData flag for a recipe on {@code chr}.
     */
    public static boolean toggleCraftFavorite(IsoGameCharacter chr, String recipeName) {
        if (chr == null || recipeName == null || recipeName.isEmpty()) {
            return false;
        }
        CraftRecipe recipe = ScriptManager.instance.getCraftRecipe(recipeName);
        String key = (recipe != null)
                ? BaseCraftingLogic.getFavouriteModDataString(recipe)
                : BaseCraftingLogic.getFavouriteModDataString(recipeName);
        if (key == null || key.isEmpty()) {
            return false;
        }
        KahluaTable md = chr.getModData();
        Object cur = md.rawget(key);
        boolean next = !(cur instanceof Boolean b && b);
        if (next) {
            md.rawset(key, Boolean.TRUE);
        } else {
            md.rawset(key, Boolean.FALSE);
        }
        return next;
    }

    /**
     * Returns full detail (inputs, outputs, required skills, maxCrafts, alternative candidates) for a selected recipe.
     */
    public static KahluaTable getCraftRecipeDetail(
            IsoGameCharacter chr,
            KahluaTable realContainersTable,
            StorageVault vault,
            boolean coolingActive,
            String recipeName,
            KahluaTable preferredTypesTable
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        CraftRecipe recipe = (recipeName != null && !recipeName.isEmpty())
                ? ScriptManager.instance.getCraftRecipe(recipeName)
                : null;
        if (chr == null || recipe == null) {
            res.rawset("found", false);
            return res;
        }

        Map<Integer, String> preferredTypes = parsePreferredTypes(preferredTypesTable);
        StockIndex stock = StockIndex.build(realContainersTable, vault, coolingActive);
        RecipeEval eval = evaluateRecipe(recipe, chr, stock, true, preferredTypes);

        res.rawset("found", true);
        res.rawset("recipeName", eval.recipeName);
        res.rawset("displayName", eval.displayName);
        res.rawset("category", eval.category);
        res.rawset("timeVal", (double) eval.timeVal);
        res.rawset("allowBatch", eval.allowBatch);
        res.rawset("learned", eval.learned);
        res.rawset("skillOk", eval.skillOk);
        res.rawset("craftable", eval.craftable);
        res.rawset("maxCrafts", (double) eval.maxCrafts);
        res.rawset("anySurfaceCraft", recipe.isAnySurfaceCraft());
        res.rawset("canBeDoneFromFloor", recipe.isCanBeDoneFromFloor());
        res.rawset("firstOutputFullType", eval.firstOutputFullType);

        KahluaTable skillsTbl = LuaManager.platform.newTable();
        if (recipe.skillRequired != null) {
            int sIdx = 1;
            for (int i = 0; i < recipe.skillRequired.size(); i++) {
                CraftRecipe.RequiredSkill req = recipe.skillRequired.get(i);
                if (req == null || req.getPerk() == null) continue;
                PerkFactory.Perk perk = req.getPerk();
                int reqLv = req.getLevel();
                int curLv = chr.getPerkLevel(perk);
                KahluaTable sr = LuaManager.platform.newTable();
                sr.rawset("perkName", safeStr(perk.getName()));
                sr.rawset("requiredLevel", (double) reqLv);
                sr.rawset("currentLevel", (double) curLv);
                sr.rawset("met", curLv >= reqLv);
                skillsTbl.rawset(sIdx++, sr);
            }
        }
        res.rawset("skills", skillsTbl);

        KahluaTable inputsTbl = LuaManager.platform.newTable();
        int iIdx = 1;
        for (int i = 0; i < eval.inputs.size(); i++) {
            InputEval ie = eval.inputs.get(i);
            KahluaTable ir = LuaManager.platform.newTable();
            ir.rawset("ioIndex", (double) ie.ioIndex);
            ir.rawset("label", ie.displayLabel);
            ir.rawset("iconFullType", ie.iconFullType);
            ir.rawset("selectedFullType", ie.selectedFullType);
            ir.rawset("hasExplicitPref", ie.hasExplicitPref);
            ir.rawset("candidateCount", (double) ie.candidateCount);
            ir.rawset("needCount", (double) ie.needCount);
            ir.rawset("havePlayer", (double) ie.havePlayer);
            ir.rawset("haveNormal", (double) ie.haveNormal);
            ir.rawset("haveFridge", (double) ie.haveFridge);
            ir.rawset("haveTotal", (double) (ie.havePlayer + ie.haveNormal + ie.haveFridge));
            ir.rawset("isKeep", ie.isKeep);
            ir.rawset("isPartialUses", ie.isPartialUses);
            ir.rawset("isItemResource", ie.isItemResource);
            ir.rawset("ignoredSubScript", ie.ignoredSubScript);
            ir.rawset("satisfied", ie.satisfied);

            if (ie.isItemResource && ie.candidateCount > 1) {
                KahluaTable candTbl = LuaManager.platform.newTable();
                List<CandidateInfo> cands = collectCandidateDetails(recipe, ie.script, chr, stock, ie.selectedFullType);
                int cIdx = 1;
                for (int c = 0; c < cands.size(); c++) {
                    CandidateInfo ci = cands.get(c);
                    KahluaTable cr = LuaManager.platform.newTable();
                    cr.rawset("fullType", ci.fullType);
                    cr.rawset("displayName", ci.displayName);
                    cr.rawset("havePlayer", (double) ci.havePlayer);
                    cr.rawset("haveNormal", (double) ci.haveNormal);
                    cr.rawset("haveFridge", (double) ci.haveFridge);
                    cr.rawset("haveTotal", (double) ci.haveTotal);
                    cr.rawset("selected", ci.selected);
                    candTbl.rawset(cIdx++, cr);
                }
                ir.rawset("candidates", candTbl);
            }
            inputsTbl.rawset(iIdx++, ir);
        }
        res.rawset("inputs", inputsTbl);

        KahluaTable outputsTbl = LuaManager.platform.newTable();
        ArrayList<OutputScript> outs = recipe.getOutputs();
        int oIdx = 1;
        if (outs != null) {
            for (int i = 0; i < outs.size(); i++) {
                OutputScript out = outs.get(i);
                if (out == null || out.getResourceType() != ResourceType.Item) continue;
                ArrayList<Item> resItems = out.getPossibleResultItems();
                if (resItems == null || resItems.isEmpty() || resItems.get(0) == null) continue;
                Item itemDef = resItems.get(0);
                KahluaTable or = LuaManager.platform.newTable();
                or.rawset("fullType", safeStr(itemDef.getFullName()));
                or.rawset("displayName", safeStr(itemDef.getDisplayName()));
                or.rawset("amount", (double) Math.max(1, out.getIntAmount()));
                outputsTbl.rawset(oIdx++, or);
            }
        }
        res.rawset("outputs", outputsTbl);
        return res;
    }

    /**
     * Plans a single craft execution step: identifies exact vault withdrawals needed (merging identical
     * zone+bucketKey requests) and tracks exact original real containers for kept tools.
     */
    public static KahluaTable planCraftStep(
            IsoGameCharacter chr,
            KahluaTable realContainersTable,
            StorageVault vault,
            boolean coolingActive,
            String recipeName,
            KahluaTable preferredTypesTable
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        KahluaTable withdrawTbl = LuaManager.platform.newTable();
        KahluaTable realToolOriginsTbl = LuaManager.platform.newTable();
        res.rawset("withdraws", withdrawTbl);
        res.rawset("realToolOrigins", realToolOriginsTbl);

        CraftRecipe recipe = (recipeName != null && !recipeName.isEmpty())
                ? ScriptManager.instance.getCraftRecipe(recipeName)
                : null;
        if (chr == null || recipe == null) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_RECIPE");
            return res;
        }

        Map<Integer, String> preferredTypes = parsePreferredTypes(preferredTypesTable);
        StockIndex stock = StockIndex.build(realContainersTable, vault, coolingActive);
        RecipeEval eval = evaluateRecipe(recipe, chr, stock, false, preferredTypes);

        if (!eval.learned) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_LEARNED");
            return res;
        }
        if (!eval.skillOk) {
            res.rawset("ok", false);
            res.rawset("reason", "MISSING_SKILL");
            return res;
        }
        if (!eval.allInputsSatisfied) {
            res.rawset("ok", false);
            res.rawset("reason", "MISSING_INPUTS");
            return res;
        }

        Map<String, WithdrawReq> merged = new LinkedHashMap<>();
        int realIdx = 1;
        for (int i = 0; i < eval.inputs.size(); i++) {
            InputEval ie = eval.inputs.get(i);
            for (int k = 0; k < ie.keptRealItems.size(); k++) {
                InventoryItem kept = ie.keptRealItems.get(k);
                ItemContainer origCont = kept.getContainer();
                if (origCont != null) {
                    KahluaTable rEntry = LuaManager.platform.newTable();
                    rEntry.rawset("item", kept);
                    rEntry.rawset("container", origCont);
                    realToolOriginsTbl.rawset(realIdx++, rEntry);
                }
            }
            for (int w = 0; w < ie.vaultWithdraws.size(); w++) {
                WithdrawReq req = ie.vaultWithdraws.get(w);
                String mKey = req.zoneName + "|" + req.bucketKey + "|" + req.isKeep;
                WithdrawReq existing = merged.get(mKey);
                if (existing == null) {
                    merged.put(mKey, new WithdrawReq(req.zoneId, req.zoneName, req.bucketKey, req.fullType, req.count, req.isKeep));
                } else {
                    existing.count += req.count;
                }
            }
        }

        int wIdx = 1;
        int totalToWithdraw = 0;
        for (WithdrawReq req : merged.values()) {
            KahluaTable row = LuaManager.platform.newTable();
            row.rawset("zone", req.zoneName);
            row.rawset("key", req.bucketKey);
            row.rawset("fullType", req.fullType);
            row.rawset("count", (double) req.count);
            row.rawset("isKeep", req.isKeep);
            withdrawTbl.rawset(wIdx++, row);
            totalToWithdraw += req.count;
        }

        res.rawset("ok", true);
        res.rawset("totalToWithdraw", (double) totalToWithdraw);
        res.rawset("timeVal", (double) eval.timeVal);
        return res;
    }
}

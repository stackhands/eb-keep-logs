/-
  Selection invariants for topRows and cmdUsage in src/usage.zig.
-/

structure Module where
  ord : Nat
  hits : Nat
  deriving BEq, DecidableEq, ReflBEq, LawfulBEq

def sample : List Module :=
  [⟨0, 1⟩, ⟨1, 5⟩, ⟨2, 5⟩, ⟨3, 0⟩, ⟨4, 2⟩]

def limit : Nat := 2

def withHit (m : Module) : Bool :=
  decide (m.hits > 0)

def before (a b : Module) : Bool :=
  if a.hits == b.hits then a.ord < b.ord else decide (a.hits > b.hits)

def insert (b : Module) : List Module → List Module
  | [] => [b]
  | x :: xs => if before b x then b :: x :: xs else x :: insert b xs

def order : List Module → List Module
  | [] => []
  | b :: xs => insert b (order xs)

def ranked (xs : List Module) : List Module :=
  order (xs.filter withHit)

def top (n : Nat) (xs : List Module) : List Module :=
  (ranked xs).take n

def omitted (n : Nat) (xs : List Module) : List Module :=
  (xs.filter withHit).filter fun m => !(top n xs).contains m

def omittedHasMore (n : Nat) (xs : List Module) : Bool :=
  (omitted n xs).any fun left =>
    (top n xs).any fun kept => decide (left.hits > kept.hits)

theorem ranking_holds_at_most_n :
    (top limit sample).length ≤ limit := by
  decide

theorem no_omitted_module_with_a_hit_has_more_hits :
    omittedHasMore limit sample = false := by
  decide

theorem a_module_without_a_hit_stays_out :
    ((⟨3, 0⟩ : Module) ∈ top 8 sample) = false := by
  decide

theorem equal_hits_keep_name_order_on_sample :
    top limit sample = [⟨1, 5⟩, ⟨2, 5⟩] := by
  decide

theorem ranking_holds_at_most_n_any (n : Nat) (xs : List Module) :
    (top n xs).length ≤ n := by
  simp [top, ranked, List.length_take]
  omega

def descHits (xs : List Module) : Prop :=
  xs.Pairwise fun earlier later => later.hits ≤ earlier.hits

theorem before_ge (a b : Module) (h : before a b = true) : b.hits ≤ a.hits := by
  unfold before at h
  by_cases hhits : a.hits = b.hits
  · simp [hhits] at h
    exact Nat.le_of_eq hhits.symm
  · simp [hhits] at h
    omega

theorem not_before_le (a b : Module) (h : before a b = false) : a.hits ≤ b.hits := by
  unfold before at h
  by_cases hhits : a.hits = b.hits
  · simp [hhits] at h
    exact Nat.le_of_eq hhits
  · simp [hhits] at h
    omega

open scoped List

theorem insert_perm (b : Module) (xs : List Module) : insert b xs ~ b :: xs := by
  induction xs with
  | nil =>
    exact List.Perm.refl _
  | cons x xs ih =>
    dsimp only [_root_.insert]
    split
    · exact List.Perm.refl _
    · exact (List.Perm.cons x ih).trans (List.Perm.swap b x xs)

theorem order_perm (xs : List Module) : order xs ~ xs := by
  induction xs with
  | nil =>
    unfold order
    exact List.Perm.refl _
  | cons b xs ih =>
    unfold order
    exact (insert_perm b (order xs)).trans (List.Perm.cons b ih)

theorem insert_desc (b : Module) (xs : List Module) (h : descHits xs) : descHits (insert b xs) := by
  induction xs with
  | nil =>
    rw [show insert b [] = [b] from rfl]
    unfold descHits
    simp [List.pairwise_cons]
  | cons x xs ih =>
    dsimp only [_root_.insert]
    split
    · rename_i hb
      have hx : x.hits ≤ b.hits := before_ge b x hb
      have hxs : descHits (x :: xs) := h
      simp only [descHits, List.pairwise_cons] at hxs ⊢
      refine ⟨?_, hxs⟩
      intro y hy
      rcases List.mem_cons.mp hy with rfl | hy
      · exact hx
      · exact Nat.le_trans (hxs.1 y hy) hx
    · rename_i hb
      have hb_le : b.hits ≤ x.hits := not_before_le b x (Bool.eq_false_iff.mpr hb)
      have hxs : descHits (x :: xs) := h
      simp only [descHits, List.pairwise_cons] at hxs ⊢
      have htail : descHits (insert b xs) := ih hxs.2
      refine ⟨?_, htail⟩
      intro y hy
      have hy' : y ∈ b :: xs := (List.Perm.mem_iff (insert_perm b xs)).mp hy
      rcases List.mem_cons.mp hy' with rfl | hy'
      · exact hb_le
      · exact hxs.1 y hy'

theorem order_desc (xs : List Module) : descHits (order xs) := by
  induction xs with
  | nil =>
    unfold order descHits
    simp
  | cons b xs ih =>
    unfold order
    exact insert_desc b (order xs) ih

theorem no_omitted_module_with_a_hit_has_more_hits_any (n : Nat) (xs : List Module) :
    omittedHasMore n xs = false := by
  simp only [omittedHasMore, List.any_eq_false]
  intro left hleft hany
  rw [List.any_eq_true] at hany
  rcases hany with ⟨kept, hkept, hgt⟩
  have hflat : left ∈ xs ∧ left ∉ top n xs ∧ withHit left = true := by
    simpa [omitted, List.mem_filter, List.contains_eq_mem] using hleft
  rcases hflat with ⟨hxs, hnot_top, hhit⟩
  have hys : left ∈ xs.filter withHit := by
    simpa [List.mem_filter] using And.intro hxs hhit
  have hleft_order : left ∈ order (xs.filter withHit) :=
    (List.Perm.mem_iff (order_perm (xs.filter withHit))).mpr hys
  have hnot : left ∉ (order (xs.filter withHit)).take n := by
    intro hin
    apply hnot_top
    simpa [top, ranked] using hin
  have hdrop : left ∈ (order (xs.filter withHit)).drop n := by
    have hmem_split : left ∈ (order (xs.filter withHit)).take n ++ (order (xs.filter withHit)).drop n := by
      simpa [List.take_append_drop] using hleft_order
    rcases List.mem_append.mp hmem_split with hin | hin
    · exact absurd hin hnot
    · exact hin
  have hkept' : kept ∈ (order (xs.filter withHit)).take n := by
    simpa [top, ranked] using hkept
  have hrel : left.hits ≤ kept.hits := by
    have hsorted := order_desc (xs.filter withHit)
    rw [← List.take_append_drop n (order (xs.filter withHit))] at hsorted
    exact (List.pairwise_append.mp hsorted).2.2 kept hkept' left hdrop
  have hgt' : left.hits > kept.hits := of_decide_eq_true hgt
  omega

def nameOrder (xs : List Module) : Prop :=
  xs.Pairwise fun earlier later => earlier.hits = later.hits → earlier.ord ≤ later.ord

theorem before_name (a b : Module) (h : before a b = true) (hd : a.hits = b.hits) :
    a.ord ≤ b.ord := by
  unfold before at h
  simp [hd] at h
  omega

theorem not_before_name (a b : Module) (h : before a b = false) (hd : a.hits = b.hits) :
    b.ord ≤ a.ord := by
  unfold before at h
  simp [hd] at h
  omega

theorem insert_name (b : Module) (xs : List Module) (hd : descHits xs) (ho : nameOrder xs) :
    nameOrder (insert b xs) := by
  induction xs with
  | nil =>
    rw [show insert b [] = [b] from rfl]
    unfold nameOrder
    simp
  | cons x xs ih =>
    dsimp only [_root_.insert]
    split
    · rename_i hb
      have hdesc : descHits (x :: xs) := hd
      have hxs : nameOrder (x :: xs) := ho
      rw [descHits, List.pairwise_cons] at hdesc
      rw [nameOrder, List.pairwise_cons] at hxs
      rw [nameOrder, List.pairwise_cons]
      refine ⟨?_, ho⟩
      intro y hy hdur
      cases List.mem_cons.mp hy with
      | inl heq =>
        cases heq
        exact before_name b x hb hdur
      | inr hy =>
        have hy_le_x : y.hits ≤ x.hits := hdesc.1 y hy
        have hx_le_b : x.hits ≤ b.hits := before_ge b x hb
        have hx_eq : x.hits = b.hits := by
          have hx_le_y : x.hits ≤ y.hits := by simpa [hdur] using hx_le_b
          omega
        have hid : b.ord ≤ x.ord := before_name b x hb hx_eq.symm
        have hxy : x.ord ≤ y.ord := hxs.1 y hy (hx_eq.trans hdur)
        exact Nat.le_trans hid hxy
    · rename_i hb
      have hdesc : descHits (x :: xs) := hd
      have hxs : nameOrder (x :: xs) := ho
      rw [descHits, List.pairwise_cons] at hdesc
      rw [nameOrder, List.pairwise_cons] at hxs
      have htail : nameOrder (insert b xs) := ih hdesc.2 hxs.2
      rw [nameOrder, List.pairwise_cons]
      refine ⟨?_, htail⟩
      intro y hy hdur
      have hy' : y ∈ b :: xs := (List.Perm.mem_iff (insert_perm b xs)).mp hy
      cases List.mem_cons.mp hy' with
      | inl heq =>
        cases heq
        exact not_before_name b x (Bool.eq_false_iff.mpr hb) hdur.symm
      | inr hy' =>
        exact hxs.1 y hy' hdur

theorem order_name (xs : List Module) : nameOrder (order xs) := by
  induction xs with
  | nil =>
    unfold order nameOrder
    simp
  | cons b xs ih =>
    unfold order
    exact insert_name b (order xs) (order_desc xs) ih

theorem equal_hits_keep_name_order (n : Nat) (xs : List Module) :
    nameOrder (top n xs) := by
  have h := order_name (xs.filter withHit)
  simp only [nameOrder, top, ranked] at h ⊢
  exact List.Pairwise.sublist (List.take_sublist n (order (xs.filter withHit))) h

theorem a_module_without_a_hit_stays_out_any (n : Nat) (xs : List Module) (m : Module)
    (hm : m ∈ top n xs) : m.hits > 0 := by
  have hm' : m ∈ ranked xs := by
    exact List.Sublist.mem (by simpa [top] using hm) (List.take_sublist n (ranked xs))
  have hmem : m ∈ xs.filter withHit :=
    (List.Perm.mem_iff (order_perm (xs.filter withHit))).mp (by simpa [ranked] using hm')
  have hhit : withHit m = true := (List.mem_filter.mp hmem).2
  simpa [withHit] using hhit

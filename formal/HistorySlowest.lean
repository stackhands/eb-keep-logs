/-
  Selection invariants for slowestBuilds and cmdHistory in src/why.zig.
-/

structure Build where
  id : Nat
  duration : Nat
  deriving BEq, DecidableEq, ReflBEq, LawfulBEq

def sample : List Build :=
  [⟨0, 10⟩, ⟨1, 40⟩, ⟨2, 40⟩, ⟨3, 25⟩, ⟨4, 5⟩]

def limit : Nat := 3

def before (a b : Build) : Bool :=
  if a.duration == b.duration then a.id < b.id else a.duration > b.duration

def insert (b : Build) : List Build → List Build
  | [] => [b]
  | x :: xs => if before b x then b :: x :: xs else x :: insert b xs

def order : List Build → List Build
  | [] => []
  | b :: xs => insert b (order xs)

def slowest (n : Nat) (xs : List Build) : List Build :=
  (order xs).take n

def omitted (n : Nat) (xs : List Build) : List Build :=
  xs.filter fun b => !(slowest n xs).contains b

def omittedIsSlower (n : Nat) (xs : List Build) : Bool :=
  (omitted n xs).any fun left =>
    (slowest n xs).any fun kept => left.duration > kept.duration

theorem selection_holds_at_most_n :
    (slowest limit sample).length ≤ limit := by
  decide

theorem no_omitted_build_is_slower :
    omittedIsSlower limit sample = false := by
  decide

theorem selection_holds_at_most_n_any (n : Nat) (xs : List Build) :
    (slowest n xs).length ≤ n := by
  simp [slowest, List.length_take]
  omega

def descDur (xs : List Build) : Prop :=
  xs.Pairwise fun earlier later => later.duration ≤ earlier.duration

theorem before_ge (a b : Build) (h : before a b = true) : b.duration ≤ a.duration := by
  unfold before at h
  by_cases hdur : a.duration = b.duration
  · simp [hdur] at h
    exact Nat.le_of_eq hdur.symm
  · simp [hdur] at h
    omega

theorem not_before_le (a b : Build) (h : before a b = false) : a.duration ≤ b.duration := by
  unfold before at h
  by_cases hdur : a.duration = b.duration
  · simp [hdur] at h
    exact Nat.le_of_eq hdur
  · simp [hdur] at h
    omega

open scoped List

theorem insert_perm (b : Build) (xs : List Build) : insert b xs ~ b :: xs := by
  induction xs with
  | nil =>
    exact List.Perm.refl _
  | cons x xs ih =>
    dsimp only [_root_.insert]
    split
    · exact List.Perm.refl _
    · exact (List.Perm.cons x ih).trans (List.Perm.swap b x xs)

theorem order_perm (xs : List Build) : order xs ~ xs := by
  induction xs with
  | nil =>
    unfold order
    exact List.Perm.refl _
  | cons b xs ih =>
    unfold order
    exact (insert_perm b (order xs)).trans (List.Perm.cons b ih)

theorem insert_desc (b : Build) (xs : List Build) (h : descDur xs) : descDur (insert b xs) := by
  induction xs with
  | nil =>
    rw [show insert b [] = [b] from rfl]
    unfold descDur
    simp [List.pairwise_cons]
  | cons x xs ih =>
    dsimp only [_root_.insert]
    split
    · rename_i hb
      have hx : x.duration ≤ b.duration := before_ge b x hb
      have hxs : descDur (x :: xs) := h
      simp only [descDur, List.pairwise_cons] at hxs ⊢
      refine ⟨?_, hxs⟩
      intro y hy
      rcases List.mem_cons.mp hy with rfl | hy
      · exact hx
      · exact Nat.le_trans (hxs.1 y hy) hx
    · rename_i hb
      have hb_le : b.duration ≤ x.duration := not_before_le b x (Bool.eq_false_iff.mpr hb)
      have hxs : descDur (x :: xs) := h
      simp only [descDur, List.pairwise_cons] at hxs ⊢
      have htail : descDur (insert b xs) := ih hxs.2
      refine ⟨?_, htail⟩
      intro y hy
      have hy' : y ∈ b :: xs := (List.Perm.mem_iff (insert_perm b xs)).mp hy
      rcases List.mem_cons.mp hy' with rfl | hy'
      · exact hb_le
      · exact hxs.1 y hy'

theorem order_desc (xs : List Build) : descDur (order xs) := by
  induction xs with
  | nil =>
    unfold order descDur
    simp
  | cons b xs ih =>
    unfold order
    exact insert_desc b (order xs) ih

theorem no_omitted_build_is_slower_any (n : Nat) (xs : List Build) :
    omittedIsSlower n xs = false := by
  simp only [omittedIsSlower, List.any_eq_false]
  intro left hleft hany
  rw [List.any_eq_true] at hany
  rcases hany with ⟨kept, hkept, hgt⟩
  have hmem : left ∈ xs ∧ (slowest n xs).contains left = false := by
    simpa [omitted, List.mem_filter] using hleft
  have hleft_order : left ∈ order xs := (List.Perm.mem_iff (order_perm xs)).mpr hmem.1
  have hnot : left ∉ (order xs).take n := by
    intro hin
    have hmem := hmem
    simp [slowest, List.contains_eq_mem, hin] at hmem
  have hdrop : left ∈ (order xs).drop n := by
    have hmem_split : left ∈ (order xs).take n ++ (order xs).drop n := by
      simpa [List.take_append_drop] using hleft_order
    rcases List.mem_append.mp hmem_split with hin | hin
    · exact absurd hin hnot
    · exact hin
  have hkept' : kept ∈ (order xs).take n := by
    simpa [slowest] using hkept
  have hrel : left.duration ≤ kept.duration := by
    have hsorted := order_desc xs
    rw [← List.take_append_drop n (order xs)] at hsorted
    exact (List.pairwise_append.mp hsorted).2.2 kept hkept' left hdrop
  have hgt' : left.duration > kept.duration := of_decide_eq_true hgt
  omega

def olderFirst (xs : List Build) : Prop :=
  xs.Pairwise fun earlier later => earlier.duration = later.duration → earlier.id ≤ later.id

theorem before_older (a b : Build) (h : before a b = true) (hd : a.duration = b.duration) :
    a.id ≤ b.id := by
  unfold before at h
  simp [hd] at h
  omega

theorem not_before_older (a b : Build) (h : before a b = false) (hd : a.duration = b.duration) :
    b.id ≤ a.id := by
  unfold before at h
  simp [hd] at h
  omega

theorem insert_older (b : Build) (xs : List Build) (hd : descDur xs) (ho : olderFirst xs) :
    olderFirst (insert b xs) := by
  induction xs with
  | nil =>
    rw [show insert b [] = [b] from rfl]
    unfold olderFirst
    simp
  | cons x xs ih =>
    dsimp only [_root_.insert]
    split
    · rename_i hb
      have hdesc : descDur (x :: xs) := hd
      have hxs : olderFirst (x :: xs) := ho
      rw [descDur, List.pairwise_cons] at hdesc
      rw [olderFirst, List.pairwise_cons] at hxs
      rw [olderFirst, List.pairwise_cons]
      refine ⟨?_, ho⟩
      intro y hy hdur
      cases List.mem_cons.mp hy with
      | inl heq =>
        cases heq
        exact before_older b x hb hdur
      | inr hy =>
        have hy_le_x : y.duration ≤ x.duration := hdesc.1 y hy
        have hx_le_b : x.duration ≤ b.duration := before_ge b x hb
        have hx_eq : x.duration = b.duration := by
          have hx_le_y : x.duration ≤ y.duration := by simpa [hdur] using hx_le_b
          omega
        have hid : b.id ≤ x.id := before_older b x hb hx_eq.symm
        have hxy : x.id ≤ y.id := hxs.1 y hy (hx_eq.trans hdur)
        exact Nat.le_trans hid hxy
    · rename_i hb
      have hdesc : descDur (x :: xs) := hd
      have hxs : olderFirst (x :: xs) := ho
      rw [descDur, List.pairwise_cons] at hdesc
      rw [olderFirst, List.pairwise_cons] at hxs
      have htail : olderFirst (insert b xs) := ih hdesc.2 hxs.2
      rw [olderFirst, List.pairwise_cons]
      refine ⟨?_, htail⟩
      intro y hy hdur
      have hy' : y ∈ b :: xs := (List.Perm.mem_iff (insert_perm b xs)).mp hy
      cases List.mem_cons.mp hy' with
      | inl heq =>
        cases heq
        exact not_before_older b x (Bool.eq_false_iff.mpr hb) hdur.symm
      | inr hy' =>
        exact hxs.1 y hy' hdur

theorem order_older_first (xs : List Build) : olderFirst (order xs) := by
  induction xs with
  | nil =>
    unfold order olderFirst
    simp
  | cons b xs ih =>
    unfold order
    exact insert_older b (order xs) (order_desc xs) ih

theorem equal_duration_keeps_older_first (n : Nat) (xs : List Build) :
    olderFirst (slowest n xs) := by
  have h := order_older_first xs
  simp only [olderFirst, slowest] at h ⊢
  exact List.Pairwise.sublist (List.take_sublist n (order xs)) h

theorem equal_duration_keeps_older_on_sample :
    slowest limit sample = [⟨1, 40⟩, ⟨2, 40⟩, ⟨3, 25⟩] := by
  decide

### A Pluto.jl notebook ###
# v1.1.2

using Markdown
using InteractiveUtils

# This Pluto notebook uses @bind for interactivity. When running this notebook outside of Pluto, the following 'mock version' of @bind gives bound variables a default value (instead of an error).
macro bind(def, element)
    #! format: off
    return quote
        local iv = try Base.loaded_modules[Base.PkgId(Base.UUID("6e696c72-6542-2067-7265-42206c756150"), "AbstractPlutoDingetjes")].Bonds.initial_value catch; b -> missing; end
        local el = $(esc(element))
        global $(esc(def)) = Core.applicable(Base.get, el) ? Base.get(el) : iv(el)
        el
    end
    #! format: on
end

# ╔═╡ b51114f2-c546-4dcb-9a55-6221777046fb
begin
	import Pkg
	Pkg.activate(mktempdir())
	Pkg.develop(path=joinpath(@__DIR__,".."))
	Pkg.add(["Climatology","MeshArrays","DataFrames","CSV","NCDatasets","Glob","CairoMakie","PlutoUI","Dates","Statistics","Logging"])
end

# ╔═╡ 0fd31d69-5cad-49e5-8f2d-48c58b95d7bf
begin
	using ArgoData, DataFrames, PlutoUI, Dates
	import Climatology, MeshArrays, CSV, NCDatasets, Glob, Logging
	using CairoMakie: Figure, Axis, Colorbar, lines!, scatter!, barplot!, hist!, vlines!, xlims!, ylims!
	using Statistics
end

# ╔═╡ 3e53f57b-428e-45df-a2e9-02d4d6b7b70e
TableOfContents()

# ╔═╡ 20a5d692-6f7a-49a7-aa0b-8460ed32cfdb
md"""# Argo geostatistics from MITprof files

This notebook goes through the existing `ArgoData.jl` workflow for geostatistics (modules `MITprofAnalysis` and `MITprofStat`). It starts from MITprof files (one file per float, or one per year) and makes csv tables, then maps of statistics of the difference between Argo profiles and a climatology (`Td=T-Te` and `Sd=S-Se`).

**In this version** : sections 1 to 6 (inputs, csv tables, status of the float array, one level with trimming, statistics for one tiling, all tilings combined). More checks and the export come next.

**Data** : a folder of MITprof files such as `MITprof_yearly/MITprof_Argo_2002.nc` (see `examples/processing_loops/loop_years.jl`) or `MITprof/<WMO>_prof.nc`. Nothing is downloaded, and nothing is written into that folder : the work folder below receives links to the selected files and all the csv files. To change the default folder, set the environment variable `ARGO_MITPROF_FOLDER` before starting Pluto.
"""

# ╔═╡ 8b187c9d-65ec-411e-a624-355cc780910c
md"""## 1. Inputs"""

# ╔═╡ 425fcbd8-c8b2-4596-8f18-a555aeca897e
begin
	data_candidates = filter(!isempty, [get(ENV,"ARGO_MITPROF_FOLDER",""),
		"/tmp/Argo_MITprof_files/MITprof_yearly",
		joinpath(@__DIR__,"..","..","MITprof_yearly")])
	data_default = normpath(data_candidates[something(findfirst(isdir,data_candidates),1)])
	bind_data = @bind data_folder TextField(80, default=data_default)
	md"""**Folder with MITprof files** (`*.nc`) : $(bind_data)"""
end

# ╔═╡ b6a6d723-b017-4da8-9285-fbc48b1994c9
files_table = let
	isdir(data_folder) || error("folder not found : $(data_folder). Please edit the path above, or set the ARGO_MITPROF_FOLDER environment variable before starting Pluto.")
	nc_list = sort(Glob.glob("*.nc", data_folder))
	isempty(nc_list) && error("no *.nc files in $(data_folder)")
	nc_rows = map(nc_list) do f
		NCDatasets.NCDataset(f) do ds
			d = collect(skipmissing(ArgoData.toDateTime(ds["prof_date"])))
			(file=basename(f), MB=round(filesize(f)/1e6, digits=1), profiles=size(ds["prof_lon"],1),
			 first_date=(isempty(d) ? missing : minimum(d)), last_date=(isempty(d) ? missing : maximum(d)))
		end
	end
	DataFrame(nc_rows)
end

# ╔═╡ ca65c579-91c3-41db-bd39-78d1c23a6ec8
begin
	bind_files = @bind selected_files MultiCheckBox(files_table.file, default=files_table.file)
	md"""**Files to use** : $(bind_files)"""
end

# ╔═╡ 728dd439-c75d-42d4-a966-8d294531926b
begin
	bind_work = @bind work_folder TextField(80, default=joinpath(tempdir(),"argo_geostats"))
	bind_recompute = @bind recompute Select([false => "reuse the files already there", true => "recompute everything"])
	md"""**Work folder** (links to the files above, and all csv files made from them) : $(bind_work)

	**Recompute?** $(bind_recompute)"""
end

# ╔═╡ cef05170-a7e0-4e75-ab35-4bb8205a9b29
work_status = let
	data_dir = abspath(data_folder)
	work_dir = abspath(work_folder)
	isempty(selected_files) && error("please select at least one file")
	if isdir(work_dir)
		realpath(work_dir) == realpath(data_dir) && error("the work folder must not be the data folder")
		if !isempty(readdir(work_dir)) && !isfile(joinpath(work_dir,"manifest.txt"))
			error("$(work_dir) is not empty and was not made by this notebook ; please choose another work folder")
		end
	end
	mkpath(work_dir)
	files = sort(collect(selected_files))
	manifest = join(["$(f) $(filesize(joinpath(data_dir,f))) $(round(Int,mtime(joinpath(data_dir,f))))" for f in files], "\n")
	manifest_file = joinpath(work_dir,"manifest.txt")
	old = isfile(manifest_file) ? read(manifest_file,String) : ""
	changed = (old != manifest)
	if changed || recompute
		#only links and csv/jld2 files made by this notebook are removed (rm of a link never touches its target)
		for f in readdir(work_dir,join=true)
			b = basename(f)
			(endswith(b,".nc") || endswith(b,".csv") || endswith(b,".jld2") || b=="manifest.txt") ? rm(f,force=true) : nothing
		end
		rm(joinpath(work_dir,"stats"), recursive=true, force=true)   #results of stat_driver depend on the files
		for f in files
			symlink(joinpath(data_dir,f), joinpath(work_dir,f))
		end
		write(manifest_file, manifest)
	end
	(folder=work_dir, files=files, rebuilt=(changed||recompute))
end

# ╔═╡ 2caea6dd-ee45-40c4-8acf-b7e718a30742
md"""## 2. csv tables

Each stage reads the netcdf files and writes csv files into the work folder. They are reused as long as the list of files has not changed.

1. `csv_of_positions` : `profile_positions.csv`, one row per profile (`ID, lon, lat, date, pos, nbT, nbS`). `pos` is the nearest point of the ECCO (LLC90) grid, and `nbT`, `nbS` are the numbers of valid levels. Profiles with a missing date are kept (`date` is `missing`) and left out later by `subset` and `trim`.
2. `csv_of_variables` : six files (`prof_T.csv`, `prof_Testim.csv`, `prof_Tweight.csv`, and the same for `S`) with one row per profile and one column per level.
3. `csv_of_levels(k)` : `k<level>.csv` with `date, T, Te, Tw, S, Se, Sw` for one level (`Te`, `Se` : climatological estimate ; `Tw`, `Sw` : weights).
"""

# ╔═╡ 3d11c21b-60a1-4211-bb1f-4ae21802de71
Γ = MeshArrays.GridLoad(ID=:LLC90, option=:light)

# ╔═╡ 54f1136b-b3cf-4102-a769-53c4d62d6fdc
csv_pos = joinpath(work_status.folder, "profile_positions.csv")

# ╔═╡ 18ddb6ce-0339-4bba-a3d4-2f9840ebd4f1
positions = let
	work_status
	if !isfile(csv_pos)
		CSV.write(csv_pos, MITprofAnalysis.csv_of_positions(work_status.folder, Γ))
	end
	CSV.read(csv_pos, DataFrame)
end

# ╔═╡ 6bb13146-13be-4fb0-98b2-07b3d98b7d6b
md"""`positions` has $(nrow(positions)) profiles from $(length(work_status.files)) file(s). Profiles with a missing date : $(count(ismissing, positions.date)). Profiles with at least one valid temperature : $(count(>(0), positions.nbT))."""

# ╔═╡ f4130ea1-d7e4-4dca-b3f2-0ca033b01734
variables_status = let
	work_status; positions
	rows = []
	for v in ("prof_T","prof_Testim","prof_Tweight","prof_S","prof_Sestim","prof_Sweight")
		f = joinpath(work_status.folder, "$(v).csv")
		secs = missing
		if !isfile(f)
			secs = @elapsed begin
				x = MITprofAnalysis.csv_of_variables(v, csv=csv_pos, path=work_status.folder)
				CSV.write(f, DataFrame(x, :auto))
			end
		end
		push!(rows, (variable=v, MB=round(filesize(f)/1e6, digits=1), seconds=(ismissing(secs) ? missing : round(secs,digits=1))))
	end
	DataFrame(rows)
end

# ╔═╡ d7d90c05-e567-4527-ac06-230009ac4068
begin
	depths = NCDatasets.NCDataset(joinpath(work_status.folder, work_status.files[1])) do ds
		Float64.(coalesce.(ds["prof_depth"][:], NaN))
	end
	bind_level = @bind level Slider(1:length(depths), default=min(10,length(depths)), show_value=true)
	md"""**Level** (1 to $(length(depths))) : $(bind_level)"""
end

# ╔═╡ ef16dea7-04ae-4b9b-9411-d10023b2e129
md"""Level $(level) is at about $(depths[level]) m depth."""

# ╔═╡ e31f4fcd-55f7-47a0-b5a7-341e6ae49d38
level_status = let
	variables_status
	f = joinpath(work_status.folder, "k$(level).csv")
	secs = missing
	if !isfile(f)
		secs = @elapsed MITprofAnalysis.csv_of_levels(level, path=work_status.folder, csv=csv_pos)
	end
	(file=f, MB=round(filesize(f)/1e6, digits=1), seconds=(ismissing(secs) ? missing : round(secs,digits=1)))
end

# ╔═╡ bec3166d-bd3c-4960-98d9-9ff717bdf02b
check_nbT = let
	variables_status
	x = CSV.read(joinpath(work_status.folder, "prof_T.csv"), DataFrame)
	nvalid = sum(count(!ismissing, c) for c in eachcol(x))
	(rows=size(x,1), levels=size(x,2), valid=nvalid, expected=sum(positions.nbT),
	 pass=(size(x,1)==nrow(positions) && nvalid==sum(positions.nbT)))
end

# ╔═╡ ebc33bd5-16eb-4db3-9898-869f7290f1ab
check_level = let
	level_status
	k = CSV.read(level_status.file, DataFrame)
	col = CSV.read(joinpath(work_status.folder, "prof_T.csv"), DataFrame, select=[level])
	(rows=nrow(k), valid=count(!ismissing, k.T),
	 pass=(nrow(k)==nrow(positions) && isequal(k.T, col[:,1]) && isequal(k.date, positions.date)))
end

# ╔═╡ c52015a8-f8b7-444f-8589-7b146469931e
md"""**Checks**

- `prof_T.csv` has $(check_nbT.rows) rows and $(check_nbT.levels) levels, with $(check_nbT.valid) valid values ; `profile_positions.csv` says $(check_nbT.expected) (`sum(nbT)`) : $(check_nbT.pass ? "✔ agree" : "✘ DISAGREE")
- `k$(level).csv` has $(check_level.rows) rows and $(check_level.valid) valid temperatures ; same values and dates as column $(level) of `prof_T.csv` and as `profile_positions.csv` : $(check_level.pass ? "✔ agree" : "✘ DISAGREE")
"""

# ╔═╡ 3842b15e-c963-4911-a52c-6e6523b15884
md"""## 3. Status of the float array

Profiles per day and floats at sea, month by month, and the positions in two selected months. Profiles without a date, and the placeholder position at 89.99S used for missing positions, are left out.
"""

# ╔═╡ 21676ead-2aa9-4051-baa5-e1d1872228bd
status_df = let
	df = dropmissing(positions, :date)
	df = df[df.lat .> -89.99, :]
	df = df[(df.date .> MITprofAnalysis.date_min) .& (df.date .< MITprofAnalysis.date_max), :]
	df.ym = year.(df.date) .+ (month.(df.date) .- 0.5) ./ 12
	df
end

# ╔═╡ ecc16628-230f-423b-b256-c371ddf347dc
monthly = let
	g = combine(groupby(status_df, :ym), :ID => length => :profiles, :ID => (x -> length(unique(x))) => :floats)
	sort!(g, :ym)
	g.days = [Dates.daysinmonth(floor(Int,y), round(Int, (y-floor(Int,y))*12+0.5)) for y in g.ym]
	g
end

# ╔═╡ f7da9df7-e185-43ad-a97b-6e9a9a2d6496
monthlabel(i) = string(floor(Int,monthly.ym[i])) * "/" * string(round(Int, (monthly.ym[i]-floor(Int,monthly.ym[i]))*12+0.5))

# ╔═╡ ccc25109-49af-4452-8941-2701ce178142
begin
	bind_month1 = @bind month1 Slider(1:nrow(monthly), default=1)
	bind_month2 = @bind month2 Slider(1:nrow(monthly), default=nrow(monthly))
	md"""**First map** : $(bind_month1)

	**Second map** : $(bind_month2)"""
end

# ╔═╡ 41f2837b-66cf-4fe1-8a50-0b9644c3cc7b
let
	f = Figure(size=(1000,700))
	#the line is broken where months are missing (no line drawn across a gap in the data)
	x1 = Float64[]; y1 = Float64[]
	for i in 1:nrow(monthly)
		if i>1 && monthly.ym[i]-monthly.ym[i-1] > 1.5/12
			push!(x1, NaN); push!(y1, NaN)
		end
		push!(x1, monthly.ym[i]); push!(y1, monthly.profiles[i]/monthly.days[i])
	end
	ax1 = Axis(f[1,1], title="number of profiles per day")
	lines!(ax1, x1, y1)
	vlines!(ax1, [monthly.ym[month1], monthly.ym[month2]], color=:red, linestyle=:dash)
	ax2 = Axis(f[1,2], title="number of floats with profiles in the month")
	barplot!(ax2, monthly.ym, monthly.floats)
	vlines!(ax2, [monthly.ym[month1], monthly.ym[month2]], color=:red, linestyle=:dash)
	for (k,i) in enumerate((month1, month2))
		ax = Axis(f[2,k], title="profile positions for " * monthlabel(i))
		tmp = status_df[status_df.ym .== monthly.ym[i], :]
		scatter!(ax, tmp.lon, tmp.lat, markersize=3)
		xlims!(ax, -180, 180); ylims!(ax, -90, 90)
	end
	f
end

# ╔═╡ 29943559-0d4e-470c-8c71-ffea7a839fae
md"""## 4. One level : anomalies and trimming

`read_pos_level(level)` joins `profile_positions.csv` with `k<level>.csv`, and adds the anomalies `Td=T-Te` and `Sd=S-Se` (data minus the climatological estimate in the file) and the weighted anomalies `Tnd`, `Snd`. Two filters are then applied before any statistics :

- `trim` removes the data points that lack `T` or `Te` (`S` or `Se`), have a weight that is not positive, or have no date ;
- `trim_high_cost` removes the points where the cost `w*d^2` (weight times squared anomaly) is above `fcmax`.

*Note* : `stat_driver` (section 5, later) reads the data with its own call to these two functions and uses `fcmax=5` ; it has no `fcmax` argument today. The slider below is for exploring the effect of the limit.
"""

# ╔═╡ 8217afd8-0264-42c8-be03-ea2f2bcb8987
level_df = let
	level_status
	df = MITprofAnalysis.read_pos_level(level, path=work_status.folder)
	MITprofAnalysis.add_climatology_factors!(df)
	df
end

# ╔═╡ c256bad2-6ad5-4389-ba16-3ad997af397d
begin
	bind_varia = @bind varia Select([:T => "temperature (T, Td)", :S => "salinity (S, Sd)"])
	bind_fcmax = @bind fcmax Slider([0.5, 1.0, 2.0, 3.0, 5.0, 8.0, 10.0, 20.0], default=5.0, show_value=true)
	md"""**Variable** : $(bind_varia)

	**fcmax**, the largest cost `w*d^2` that is kept : $(bind_fcmax)"""
end

# ╔═╡ 61c5a0c9-bf81-4ae8-ba96-4e2248d707d3
funnel = let
	df = level_df
	(x, xe, xw, xd) = (varia==:T ? (:T,:Te,:Tw,:Td) : (:S,:Se,:Sw,:Sd))
	#conditions of `trim`, counted here from the columns
	ok_date = (!ismissing).(df.date)
	ok_value = ok_date .& coalesce.(isfinite.(df[!,x]), false) .& coalesce.(isfinite.(df[!,xe]), false)
	ok_weight = ok_value .& coalesce.(df[!,xw] .> 0, false)
	#the package functions
	trimmed = MITprofAnalysis.trim(df, varia)
	kept = MITprofAnalysis.trim_high_cost(trimmed, varia, fcmax=fcmax)
	cost = trimmed[!,xw] .* trimmed[!,xd].^2
	dropped = trimmed[.!coalesce.(cost .<= fcmax, false), :]
	counts = [nrow(df), sum(ok_date), sum(ok_value), sum(ok_weight), nrow(trimmed), nrow(kept)]
	table = DataFrame(step=["profiles in the positions table", "with a date", "with finite $(x) and $(xe)", "with weight $(xw) > 0",
		"left by trim", "left by trim_high_cost (fcmax = $(fcmax))"],
		profiles=counts, percent=round.(100 .* counts ./ counts[1], digits=1))
	(table=table, trimmed=trimmed, kept=kept, dropped=dropped, cols=(x,xd,xw),
	 pass=(sum(ok_weight)==nrow(trimmed) && nrow(dropped)==nrow(trimmed)-nrow(kept)))
end

# ╔═╡ 4681e086-39c9-45bc-bb8c-3df3618820d2
funnel.table

# ╔═╡ d076cf92-2c4e-49bb-8644-cd745bc8aa46
let
	(x, xd, xw) = funnel.cols
	d = collect(skipmissing(funnel.trimmed[!,xd]))
	cost = collect(skipmissing(funnel.trimmed[!,xw] .* funnel.trimmed[!,xd].^2))
	lim = quantile(abs.(d), 0.999)
	f = Figure(size=(1000,380))
	ax1 = Axis(f[1,1], xlabel=(varia==:T ? "°C" : "psu"),
		title="$(xd) after trim : mean $(round(mean(d),digits=3)+0.0), median $(round(median(d),digits=3)+0.0)")
	hist!(ax1, d[abs.(d) .<= lim], bins=range(-lim, lim, length=81))
	ax2 = Axis(f[1,2], xlabel="cost w*d^2",
		title="cost after trim : mean $(round(mean(cost),digits=2)), median $(round(median(cost),digits=2)) ($(count(>(20),cost)) above 20 not shown)")
	hist!(ax2, cost[cost .<= 20], bins=range(0, 20, length=81))
	vlines!(ax2, [fcmax], color=:red, linestyle=:dash)
	f
end

# ╔═╡ d8141354-afd9-46e1-8fd4-674128be281d
let
	dr = funnel.dropped
	n = nrow(dr)
	idx = 1:max(1, n ÷ 20000):n
	f = Figure(size=(1000,420))
	ax = Axis(f[1,1], title="profiles dropped by the cost limit (fcmax = $(fcmax)) : $(n) in all, $(length(idx)) shown")
	n>0 && scatter!(ax, dr.lon[idx], dr.lat[idx], markersize=3, color=:red)
	xlims!(ax, -180, 180); ylims!(ax, -90, 90)
	f
end

# ╔═╡ a737f831-1857-48e3-bd06-13191bc8a70a
check_factors = let
	df = level_df
	ok = (!ismissing).(df.date)
	(missing_dates=count(.!ok),
	 pass = all(ismissing, df.fac0[.!ok]) && all(ismissing, df.rec0[.!ok]) &&
	        all(x -> isapprox(x,1.0), df.fac0[ok] .+ df.fac1[ok]) &&
	        all(x -> 1 <= x <= 12, df.rec0[ok]) && all(x -> 1 <= x <= 12, df.rec1[ok]))
end

# ╔═╡ 7446d004-4e1c-4e6c-9e82-c5ff31bb2855
check_direct = let
	nps = [NCDatasets.NCDataset(ds -> size(ds["prof_lon"],1), joinpath(work_status.folder,f)) for f in work_status.files]
	offs = cumsum([0; nps[1:end-1]])
	#value at `level`, whatever the order of the two dimensions
	read_level(ds, name) = (v = ds[name]; a = Array(v); NCDatasets.dimnames(v)[1]=="iDEPTH" ? a[level,:] : a[:,level])
	res = map(unique([1, length(nps)])) do i
		NCDatasets.NCDataset(joinpath(work_status.folder, work_status.files[i])) do ds
			rows = offs[i]+1:offs[i]+nps[i]
			T = read_level(ds,"prof_T"); Te = read_level(ds,"prof_Testim")
			S = read_level(ds,"prof_S"); Se = read_level(ds,"prof_Sestim")
			(file=work_status.files[i], rows=length(rows),
			 pass=(isequal(T, level_df.T[rows]) && isequal(T.-Te, level_df.Td[rows]) && isequal(S.-Se, level_df.Sd[rows])))
		end
	end
	(files=DataFrame(res), names=join([r.file for r in res], " and "), pass=all(r.pass for r in res))
end

# ╔═╡ 4c88f83e-5224-4b5b-b8e0-96352dab9594
md"""**Checks**

- Counts : the profiles that satisfy the conditions of `trim`, counted here from the columns, are the ones `MITprofAnalysis.trim` leaves, and those kept and dropped by the cost limit add up to that total : $(funnel.pass ? "✔ agree" : "✘ DISAGREE")
- Anomalies : `T`, `Td=T-Te` and `Sd=S-Se` at level $(level) equal the values read directly from the netcdf files, for $(check_direct.names) : $(check_direct.pass ? "✔ agree" : "✘ DISAGREE")
- Time factors : `fac0+fac1=1`, months in 1 to 12, and `missing` for the $(check_factors.missing_dates) profile(s) without a date : $(check_factors.pass ? "✔ agree" : "✘ DISAGREE")
"""

# ╔═╡ bd3d6781-0b08-410d-9c49-2a1fcece6230
md"""## 5. One tiling : statistics on the model grid

The profiles are grouped by *tile*, a block of `npoint` by `npoint` points of the ECCO (LLC90) grid, and `stat_monthly!` computes statistics of the anomalies in each tile, for the profiles of a time window of `nmon` months centred on the chosen month. Tiles with fewer than `nobs` profiles are left empty. The statistics are `mean`, `median`, `n` (number of profiles), and `bias` and `err`, which are bootstrap estimates (100 resamples, so they change a little from one run to the next).

The profiles are those kept in section 4, so the variable and the `fcmax` slider of section 4 apply here.
"""

# ╔═╡ 00364aa2-2252-487f-a8df-e7d6e44228d9
G = GriddedFields.load()

# ╔═╡ d4c84abc-9907-4acd-ba6a-585ad7b0b332
XCYC = (lon = MeshArrays.write(G.Γ.XC), lat = MeshArrays.write(G.Γ.YC))

# ╔═╡ c0d7114b-364e-4181-b2fa-bebb995c7479
begin
	#months of the time window, as in stat_monthly! : nmon=1 is the month itself, 3 adds one month on each side, 5 adds two
	time_window(y, m, nmon) = (DateTime(y,m,1) - Month((nmon-1)÷2), DateTime(y,m,1) + Month((nmon-1)÷2+1))

	#statistics of each tile, recomputed without groupby, with the same rules as `subset` (date above d0 and up to d1, position inside the limits)
	function tile_stats(df, tile, va, d0, d1)
		vals = Dict{Int,Vector{Float64}}()
		(dates, x, pos, lon, lat) = (df.date, df[!,va], df.pos, df.lon, df.lat)
		for i in eachindex(dates)
			d = dates[i]
			(ismissing(d) || !(d0 < d <= d1)) && continue
			(lon[i] > -180 && lon[i] <= 180 && lat[i] > -90 && lat[i] <= 90) || continue
			push!(get!(vals, Int(tile[pos[i]]), Float64[]), x[i])
		end
		tiles = collect(keys(vals))
		DataFrame(tile=tiles, n=[length(vals[t]) for t in tiles], mean=[mean(vals[t]) for t in tiles], median=[median(vals[t]) for t in tiles])
	end

	#compare the table made by the package with the one made above
	function compare_tile_stats(sdf, mine)
		a = DataFrame(tile=Int.(sdf.tile), n=sdf.n, mean=sdf.mean, median=sdf.median)
		same_tiles = (Set(a.tile) == Set(mine.tile))
		j = innerjoin(a, mine, on=:tile, makeunique=true)
		same_n = all(j.n .== j.n_1)
		dmean = isempty(j) ? 0.0 : maximum(abs.(j.mean .- j.mean_1))
		dmedian = isempty(j) ? 0.0 : maximum(abs.(j.median .- j.median_1))
		(tiles=nrow(a), same_tiles=same_tiles, same_n=same_n, max_dmean=dmean, max_dmedian=dmedian,
		 pass = same_tiles && same_n && dmean <= 1e-10 && dmedian <= 1e-10)
	end

	#map of the 90 x 1170 array `a` (NaN = blank) on row `row` of figure `f`
	function map_stat!(f, row, a, XCYC; rng, ttl, cmap=:balance)
		ii = findall(isfinite, a)
		ax = Axis(f[row,1], title=ttl)
		sc = scatter!(ax, XCYC.lon[ii], XCYC.lat[ii], color=a[ii], colorrange=rng, colormap=cmap, markersize=4, rasterize=2)
		xlims!(ax, -180, 180); ylims!(ax, -90, 90)
		Colorbar(f[row,2], sc)
		f
	end
end

# ╔═╡ 7805a11f-1472-4ecc-b068-40ec641d2181
begin
	years_available = sort(unique(year.(skipmissing(positions.date))))
	bind_npoint = @bind npoint Select([30, 18, 15, 10, 6, 5, 3, 2, 1], default=10)
	bind_nmon = @bind nmon Select([1, 3, 5], default=3)
	bind_nobs = @bind nobs Select([1, 3, 5, 10, 20, 30, 50, 100], default=5)
	bind_year = @bind year5 Select(years_available, default=years_available[end])
	bind_month = @bind month5 Slider(1:12, default=6, show_value=true)
	bind_sta5 = @bind sta5 Select([:mean => "mean", :median => "median", :n => "number of profiles", :err => "bootstrap standard error", :bias => "bootstrap bias"])
	bind_rng = @bind rng5 Slider([0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 3.0], default=1.0, show_value=true)
	md"""**Tile size** (points of the grid, per side) : $(bind_npoint)

	**Months in the time window** : $(bind_nmon)

	**Fewest profiles in a tile** : $(bind_nobs)

	**Year** : $(bind_year)  **Month** : $(bind_month)

	**Statistic** : $(bind_sta5)

	**Color range** (± °C or psu) : $(bind_rng)"""
end

# ╔═╡ c54c59b1-f57b-4c7c-b53b-b00bcd2195dc
tiling = let
	Gl = merge(G, (tile = copy(G.tile),))     #update_tile! changes G.tile : work on a copy
	GriddedFields.update_tile!(Gl, npoint)
	va = (varia==:T ? :Td : :Sd)
	ar = Gl.array()
	sdf = MITprofStat.stat_monthly!(ar, funnel.kept, va, sta5, year5, month5, Gl, nmon=nmon, nobs=nobs)
	(d0, d1) = time_window(year5, month5, nmon)
	nwin = count(d -> !ismissing(d) && d0 < d <= d1, funnel.kept.date)
	(G=Gl, va=va, ar=ar, sdf=sdf, d0=d0, d1=d1, nwin=nwin, ntiles=nrow(sdf), nmapped=count(>=(nobs), sdf.n))
end;

# ╔═╡ 2679aa8a-b613-4186-817c-ea54d35692d6
let
	a = Float64.(coalesce.(tiling.ar, NaN))
	ii = findall(isfinite, a)
	if sta5 == :n
		rng = (0, isempty(ii) ? 1 : max(1, quantile(a[ii], 0.95)))
		cmap = :viridis
	elseif sta5 in (:err, :bias)
		rng = (sta5==:err ? (0, rng5) : (-rng5/5, rng5/5))
		cmap = (sta5==:err ? :viridis : :balance)
	else
		rng = (-rng5, rng5)
		cmap = :balance
	end
	ttl = "$(tiling.va), $(sta5) : $(year5)/$(month5), window of $(nmon) month(s), tiles of $(npoint)x$(npoint) points, at least $(nobs) profile(s)"
	f = Figure(size=(1000,450))
	map_stat!(f, 1, a, XCYC; rng=rng, ttl=ttl, cmap=cmap)
	f
end

# ╔═╡ eeb82e7f-70fb-4d7d-b831-749f26b0422e
md"""The window is $(tiling.d0) to $(tiling.d1). It holds $(tiling.nwin) profiles in $(tiling.ntiles) tiles ; $(tiling.nmapped) tiles have at least $(nobs) profiles and are drawn."""

# ╔═╡ c7502cbb-316c-4dc4-9aa9-d217dddb254c
check_tile_stats = let
	mine = tile_stats(funnel.kept, tiling.G.tile, tiling.va, tiling.d0, tiling.d1)
	cmp = compare_tile_stats(tiling.sdf, mine)
	#the map : the value of the tile at every grid point of the tile, empty if the tile has fewer than nobs profiles
	array_pass = missing
	if sta5 in (:mean, :median, :n)
		val = Dict(Int(r.tile) => Float64(getproperty(r, sta5)) for r in eachrow(mine) if r.n >= nobs)
		expected = [get(val, Int(t), missing) for t in tiling.G.tile]
		array_pass = true
		for i in eachindex(expected)
			x = tiling.ar[i]; y = expected[i]
			if ismissing(x) != ismissing(y) || (!ismissing(x) && !isapprox(x, y, atol=1e-10))
				array_pass = false; break
			end
		end
	end
	(cmp..., array_pass=array_pass, pass = cmp.pass && (ismissing(array_pass) || array_pass))
end

# ╔═╡ ec9047a2-e62f-4099-824d-cbca36fc1b98
check_add_tile = let
	df = DataFrame(pos = funnel.kept.pos)
	MITprofAnalysis.add_tile!(df, G.Γ, npoint)
	(pass = isequal(df[!,Symbol("id$(npoint)")], tiling.G.tile[df.pos]),)
end

# ╔═╡ 142c38cf-b952-44a6-af84-640359e0cd20
md"""**Checks**

- Statistics of each tile : for $(check_tile_stats.tiles) tiles, the numbers of profiles, means and medians that I recompute here directly from the profiles, without `groupby`, equal those of `stat_monthly!` (largest differences : $(check_tile_stats.max_dmean) in the mean, $(check_tile_stats.max_dmedian) in the median) : $(check_tile_stats.pass ? "✔ agree" : "✘ DISAGREE")
- Map : $(ismissing(check_tile_stats.array_pass) ? "not checked for this statistic (bootstrap estimates are random)" : "every grid point holds the value of its tile, and is empty when the tile has too few profiles : " * (check_tile_stats.array_pass ? "✔ agree" : "✘ DISAGREE"))
- Tile numbers : `add_tile!` gives the same tile for every profile as the tiles used by `stat_monthly!` : $(check_add_tile.pass ? "✔ agree" : "✘ DISAGREE")
"""

# ╔═╡ 68e69030-9a92-4b5d-b2ca-4446944121b0
md"""## 6. All tilings combined

`geostat_config` writes the file `argostats_mappings.nc` with 9 tilings, each with a 5-month window, from coarse tiles with many required profiles (30 by 30 points, at least 100 profiles) to single grid points (at least 3 profiles). `stat_driver` computes the statistics of every tile of every tiling, for every month of the years in the files, and appends them to `Td_k<level>_stats.csv`. `stat_combine` then averages the tilings for one month : the coarse tiles fill in the gaps of the fine ones.

Points without data are 0 in the output of `stat_combine` and are left blank below. The map shows the month and year chosen in section 5.

*Limit of `stat_driver`* : it reads only the temperature columns, so this section works for temperature only (`stat_driver(varia=:Sd)` stops with an error about the missing column `Sd`).
"""

# ╔═╡ deae5346-6b96-4692-b086-87338ac5a47d
begin
	bind_run = @bind run_all CheckBox(default=false)
	md"""**Compute the 9 tilings** : $(bind_run) (takes about a minute for 4 years of data ; the results are kept in the work folder)"""
end

# ╔═╡ 07bd0e7f-051b-4c67-a49c-25539f2b2766
tiling_config = MITprofStat.basic_config(preset=1)

# ╔═╡ 3b772f4c-2aed-409f-b0fa-113c5f831059
all_tilings = let
	level_status
	if varia != :T
		(status = :not_supported,)
	elseif !run_all
		(status = :not_run,)
	else
		stats_dir = joinpath(work_status.folder, "stats")
		mkpath(stats_dir)
		years = sort(unique(year.(skipmissing(positions.date))))
		stats_csv = joinpath(stats_dir, "Td_k$(level)_stats.csv")
		MITprofStat.geostat_config(output_path=stats_dir, years=years)
		nmaps = nrow(tiling_config)
		have = isfile(stats_csv) ? length(unique(CSV.read(stats_csv, DataFrame, select=[:nmap]).nmap)) : 0
		logs = ""
		secs = 0.0
		if have < nmaps
			io = IOBuffer()
			secs = @elapsed Logging.with_logger(Logging.SimpleLogger(io, Logging.Warn)) do
				for nmap in 1:nmaps
					f = MITprofStat.stat_driver(; varia=:Td, level=level, nmap=nmap, sta=:mean,
						output_path=stats_dir, input_path=work_status.folder, output_to_file=true)
					rm(f, force=true)    #stat_driver also leaves a temporary csv file for each tiling
				end
			end
			logs = String(take!(io))
		end
		(status = (have < nmaps ? :computed : :reused), years=years, nmaps=nmaps, stats_dir=stats_dir,
		 stats_csv=stats_csv, seconds=secs, logs=logs)
	end
end

# ╔═╡ 77f48d17-197e-4b0c-979b-974844d26e2a
all_tilings_text = if all_tilings.status == :not_supported
	md"""⚠ `stat_driver` works for temperature only : choose temperature in section 4."""
elseif all_tilings.status == :not_run
	md"""Tick the box above to compute the 9 tilings."""
elseif all_tilings.status == :reused
	md"""The statistics were already in the work folder : `$(all_tilings.stats_csv)`."""
else
	md"""Computed in $(round(all_tilings.seconds, digits=1)) seconds, written to `$(all_tilings.stats_csv)`. Warnings printed while it ran : $(count("MmapIO", all_tilings.logs)) of the kind `Opening file with JLD2.MmapIO failed, falling back to IOStream`, and $(count("Warning", all_tilings.logs) - count("MmapIO", all_tilings.logs)) others."""
end

# ╔═╡ 1d453191-14b1-4107-8756-343414a9982d
stats_all = (all_tilings.status in (:computed, :reused) ? CSV.read(all_tilings.stats_csv, DataFrame) : nothing)

# ╔═╡ a25633bb-533b-493b-9f86-1982056e94a6
tilings_table = if isnothing(stats_all)
	nothing
else
	g = combine(groupby(stats_all, :nmap), nrow => :rows, :tile => (x -> length(unique(x))) => :tiles, :n => sum => :profile_counts)
	DataFrame(nmap=g.nmap, npoint=Int.(tiling_config.npoint[g.nmap]), nmon=Int.(tiling_config.nmon[g.nmap]),
		nobs=Int.(tiling_config.nobs[g.nmap]), tiles=g.tiles, rows=g.rows)
end

# ╔═╡ ede6e63a-bccf-4aed-abfe-09053035a6ce
begin
	bind_sta6 = @bind sta6 Select([:mean => "mean", :median => "median"])
	md"""**Statistic to map** : $(bind_sta6)"""
end

# ╔═╡ 0e66bd11-749f-4461-8c18-c2a24e2a22e0
combined = if isnothing(stats_all)
	nothing
else
	rec = (findfirst(==(year5), all_tilings.years) - 1) * 12 + month5
	Gc = merge(G, (tile = copy(G.tile),))     #stat_combine changes G.tile : work on a copy
	m_mean = MITprofStat.stat_combine(Gc, level, :Td, rec, input_path=all_tilings.stats_dir, sta=:mean)
	m_median = MITprofStat.stat_combine(Gc, level, :Td, rec, input_path=all_tilings.stats_dir, sta=:median)
	(rec=rec, mean=m_mean, median=m_median)
end

# ╔═╡ 40ecc447-ad86-4314-9b0c-ad597f0aea0b
if isnothing(combined)
	md"""(nothing to show yet)"""
else
	shown = Float64.(sta6 == :mean ? combined.mean : combined.median)
	shown[shown .== 0] .= NaN
	dif = Float64.(combined.median .- combined.mean)
	dif[(combined.median .== 0) .| (combined.mean .== 0)] .= NaN
	rdif = isempty(filter(isfinite, dif)) ? 0.1 : max(0.05, quantile(abs.(filter(isfinite, dif)), 0.98))
	f = Figure(size=(1000,900))
	map_stat!(f, 1, shown, XCYC; rng=(-rng5, rng5), ttl="Td, $(sta6) of the 9 tilings combined : $(year5)/$(month5) (record $(combined.rec))")
	map_stat!(f, 2, dif, XCYC; rng=(-rdif, rdif), ttl="median minus mean of the combined tilings (98th percentile of the absolute difference : $(round(rdif, digits=2)))")
	f
end

# ╔═╡ b21e1e41-14ab-48f7-accd-4e94ebde6a98
begin
	bind_nmap = @bind nmap6 Select([k => "$(k) : tiles of $(Int(tiling_config.npoint[k]))x$(Int(tiling_config.npoint[k])) points, at least $(Int(tiling_config.nobs[k])) profiles" for k in 1:nrow(tiling_config)], default=4)
	md"""**Tiling to check** : $(bind_nmap)"""
end

# ╔═╡ 17ef3d7b-5a7a-4958-a2f1-9fe7b2ef6859
check_driver = if isnothing(stats_all)
	nothing
else
	npt = Int(tiling_config.npoint[nmap6]); nmo = Int(tiling_config.nmon[nmap6])
	yi = findfirst(==(year5), all_tilings.years)
	rows = stats_all[(stats_all.nmap .== nmap6) .& (stats_all.y .== yi) .& (stats_all.m .== month5), :]
	#the tiles written by geostat_config in argostats_mappings.nc, and the same made again here
	filmap = joinpath(all_tilings.stats_dir, "argostats_mappings.nc")
	tile_file = NCDatasets.NCDataset(ds -> Float64.(ds["mapping"][:,:,nmap6]), filmap)
	Gl = merge(G, (tile = copy(G.tile),))
	GriddedFields.update_tile!(Gl, npt)
	#stat_driver always keeps the points with a cost of 5 or less
	kept5 = MITprofAnalysis.trim_high_cost(funnel.trimmed, :T, fcmax=5.0)
	(d0, d1) = time_window(year5, month5, nmo)
	mine = tile_stats(kept5, tile_file, :Td, d0, d1)
	cmp = compare_tile_stats(rows, mine)
	(nmap=nmap6, npoint=npt, same_tile_map=isequal(tile_file, Gl.tile), cmp...)
end

# ╔═╡ 5efddb2e-c82e-4a98-abb1-e6e450152f6c
check_combine = if isnothing(stats_all)
	nothing
else let
	filmap = joinpath(all_tilings.stats_dir, "argostats_mappings.nc")
	(mapping, nobs_all) = NCDatasets.NCDataset(ds -> (ds["mapping"][:,:,:], ds["nobs"][:]), filmap)
	yi = findfirst(==(year5), all_tilings.years)
	st = stats_all[(stats_all.y .== yi) .& (stats_all.m .== month5), :]
	lookup = Dict((r.nmap, Int(r.tile)) => (r.n, getproperty(r, sta6)) for r in eachrow(st))
	cmap_ = (sta6 == :mean ? combined.mean : combined.median)
	pts = findall(x -> isfinite(x) && x != 0, cmap_)
	sample = pts[1:max(1, length(pts) ÷ 300):end]
	maxdiff = 0.0
	for p in sample
		(s, c) = (0.0, 0)
		for k in 1:all_tilings.nmaps
			r = get(lookup, (k, Int(mapping[p, k])), nothing)
			if !isnothing(r) && r[1] >= nobs_all[k]
				s += r[2]; c += 1
			end
		end
		maxdiff = max(maxdiff, abs(s / max(c, all_tilings.nmaps/2) - cmap_[p]))
	end
	(points=length(sample), nonzero=length(pts), max_diff=maxdiff, pass = maxdiff <= 1e-9)
end end

# ╔═╡ 1b113de1-79f1-4600-978c-9bd0e0cc088e
if isnothing(stats_all)
	md"""*The checks below need the tilings to be computed (tick the box above).*"""
else
	agree(b) = b ? "✔ agree" : "✘ DISAGREE"
	Markdown.parse(join([
		"**Checks**",
		"",
		"- Statistics of tiling $(check_driver.nmap), tiles of $(check_driver.npoint)x$(check_driver.npoint) points, for $(year5)/$(month5) : for $(check_driver.tiles) tiles, the numbers of profiles, means and medians written by `stat_driver` equal those that I recompute here from the profiles. Largest differences : $(check_driver.max_dmean) in the mean, $(check_driver.max_dmedian) in the median : $(agree(check_driver.pass))",
		"- Tile numbers : the tiles written by `geostat_config` for this tiling are those made by `update_tile!` : $(agree(check_driver.same_tile_map))",
		"- Combined map : at $(check_combine.points) points, taken evenly among the $(check_combine.nonzero) points with data, the value of `stat_combine` is the average of the values of the tiles that have enough profiles, divided by the larger of their number and half the number of tilings. Largest difference $(check_combine.max_diff) : $(agree(check_combine.pass))",
	], "\n"))
end

# ╔═╡ Cell order:
# ╟─b51114f2-c546-4dcb-9a55-6221777046fb
# ╟─0fd31d69-5cad-49e5-8f2d-48c58b95d7bf
# ╟─3e53f57b-428e-45df-a2e9-02d4d6b7b70e
# ╟─20a5d692-6f7a-49a7-aa0b-8460ed32cfdb
# ╟─8b187c9d-65ec-411e-a624-355cc780910c
# ╟─425fcbd8-c8b2-4596-8f18-a555aeca897e
# ╟─b6a6d723-b017-4da8-9285-fbc48b1994c9
# ╟─ca65c579-91c3-41db-bd39-78d1c23a6ec8
# ╟─728dd439-c75d-42d4-a966-8d294531926b
# ╟─cef05170-a7e0-4e75-ab35-4bb8205a9b29
# ╟─2caea6dd-ee45-40c4-8acf-b7e718a30742
# ╟─3d11c21b-60a1-4211-bb1f-4ae21802de71
# ╟─54f1136b-b3cf-4102-a769-53c4d62d6fdc
# ╟─18ddb6ce-0339-4bba-a3d4-2f9840ebd4f1
# ╟─6bb13146-13be-4fb0-98b2-07b3d98b7d6b
# ╟─f4130ea1-d7e4-4dca-b3f2-0ca033b01734
# ╟─d7d90c05-e567-4527-ac06-230009ac4068
# ╟─ef16dea7-04ae-4b9b-9411-d10023b2e129
# ╟─e31f4fcd-55f7-47a0-b5a7-341e6ae49d38
# ╟─bec3166d-bd3c-4960-98d9-9ff717bdf02b
# ╟─ebc33bd5-16eb-4db3-9898-869f7290f1ab
# ╟─c52015a8-f8b7-444f-8589-7b146469931e
# ╟─3842b15e-c963-4911-a52c-6e6523b15884
# ╟─21676ead-2aa9-4051-baa5-e1d1872228bd
# ╠═ecc16628-230f-423b-b256-c371ddf347dc
# ╟─f7da9df7-e185-43ad-a97b-6e9a9a2d6496
# ╟─ccc25109-49af-4452-8941-2701ce178142
# ╟─41f2837b-66cf-4fe1-8a50-0b9644c3cc7b
# ╟─29943559-0d4e-470c-8c71-ffea7a839fae
# ╟─8217afd8-0264-42c8-be03-ea2f2bcb8987
# ╟─c256bad2-6ad5-4389-ba16-3ad997af397d
# ╟─61c5a0c9-bf81-4ae8-ba96-4e2248d707d3
# ╠═4681e086-39c9-45bc-bb8c-3df3618820d2
# ╟─d076cf92-2c4e-49bb-8644-cd745bc8aa46
# ╟─d8141354-afd9-46e1-8fd4-674128be281d
# ╟─a737f831-1857-48e3-bd06-13191bc8a70a
# ╟─7446d004-4e1c-4e6c-9e82-c5ff31bb2855
# ╟─4c88f83e-5224-4b5b-b8e0-96352dab9594
# ╟─bd3d6781-0b08-410d-9c49-2a1fcece6230
# ╟─00364aa2-2252-487f-a8df-e7d6e44228d9
# ╟─d4c84abc-9907-4acd-ba6a-585ad7b0b332
# ╟─c0d7114b-364e-4181-b2fa-bebb995c7479
# ╟─7805a11f-1472-4ecc-b068-40ec641d2181
# ╠═c54c59b1-f57b-4c7c-b53b-b00bcd2195dc
# ╟─2679aa8a-b613-4186-817c-ea54d35692d6
# ╟─eeb82e7f-70fb-4d7d-b831-749f26b0422e
# ╟─c7502cbb-316c-4dc4-9aa9-d217dddb254c
# ╟─ec9047a2-e62f-4099-824d-cbca36fc1b98
# ╟─142c38cf-b952-44a6-af84-640359e0cd20
# ╟─68e69030-9a92-4b5d-b2ca-4446944121b0
# ╟─deae5346-6b96-4692-b086-87338ac5a47d
# ╟─07bd0e7f-051b-4c67-a49c-25539f2b2766
# ╟─3b772f4c-2aed-409f-b0fa-113c5f831059
# ╟─77f48d17-197e-4b0c-979b-974844d26e2a
# ╟─1d453191-14b1-4107-8756-343414a9982d
# ╟─a25633bb-533b-493b-9f86-1982056e94a6
# ╟─ede6e63a-bccf-4aed-abfe-09053035a6ce
# ╟─0e66bd11-749f-4461-8c18-c2a24e2a22e0
# ╟─40ecc447-ad86-4314-9b0c-ad597f0aea0b
# ╟─b21e1e41-14ab-48f7-accd-4e94ebde6a98
# ╟─17ef3d7b-5a7a-4958-a2f1-9fe7b2ef6859
# ╟─5efddb2e-c82e-4a98-abb1-e6e450152f6c
# ╟─1b113de1-79f1-4600-978c-9bd0e0cc088e

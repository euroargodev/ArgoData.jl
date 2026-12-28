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
	Pkg.add(["Climatology","MeshArrays","DataFrames","CSV","NCDatasets","Glob","CairoMakie","PlutoUI","Dates"])
end

# ╔═╡ 0fd31d69-5cad-49e5-8f2d-48c58b95d7bf
begin
	using ArgoData, DataFrames, PlutoUI, Dates
	import Climatology, MeshArrays, CSV, NCDatasets, Glob
	using CairoMakie: Figure, Axis, lines!, scatter!, barplot!, vlines!, xlims!, ylims!
end

# ╔═╡ 3e53f57b-428e-45df-a2e9-02d4d6b7b70e
TableOfContents()

# ╔═╡ 20a5d692-6f7a-49a7-aa0b-8460ed32cfdb
md"""# Argo geostatistics from MITprof files

This notebook goes through the existing `ArgoData.jl` workflow for geostatistics (modules `MITprofAnalysis` and `MITprofStat`). It starts from MITprof files (one file per float, or one per year) and makes csv tables, then maps of statistics of the difference between Argo profiles and a climatology (`Td=T-Te` and `Sd=S-Se`).

**In this version** : sections 1 to 3 (inputs, csv tables, status of the float array). Statistics, maps and checks come next.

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

# ╔═╡ Cell order:
# ╟─b51114f2-c546-4dcb-9a55-6221777046fb
# ╟─0fd31d69-5cad-49e5-8f2d-48c58b95d7bf
# ╟─3e53f57b-428e-45df-a2e9-02d4d6b7b70e
# ╟─20a5d692-6f7a-49a7-aa0b-8460ed32cfdb
# ╟─8b187c9d-65ec-411e-a624-355cc780910c
# ╠═425fcbd8-c8b2-4596-8f18-a555aeca897e
# ╠═b6a6d723-b017-4da8-9285-fbc48b1994c9
# ╠═ca65c579-91c3-41db-bd39-78d1c23a6ec8
# ╠═728dd439-c75d-42d4-a966-8d294531926b
# ╠═cef05170-a7e0-4e75-ab35-4bb8205a9b29
# ╟─2caea6dd-ee45-40c4-8acf-b7e718a30742
# ╠═3d11c21b-60a1-4211-bb1f-4ae21802de71
# ╠═54f1136b-b3cf-4102-a769-53c4d62d6fdc
# ╠═18ddb6ce-0339-4bba-a3d4-2f9840ebd4f1
# ╟─6bb13146-13be-4fb0-98b2-07b3d98b7d6b
# ╠═f4130ea1-d7e4-4dca-b3f2-0ca033b01734
# ╠═d7d90c05-e567-4527-ac06-230009ac4068
# ╟─ef16dea7-04ae-4b9b-9411-d10023b2e129
# ╠═e31f4fcd-55f7-47a0-b5a7-341e6ae49d38
# ╠═bec3166d-bd3c-4960-98d9-9ff717bdf02b
# ╠═ebc33bd5-16eb-4db3-9898-869f7290f1ab
# ╟─c52015a8-f8b7-444f-8589-7b146469931e
# ╟─3842b15e-c963-4911-a52c-6e6523b15884
# ╠═21676ead-2aa9-4051-baa5-e1d1872228bd
# ╠═ecc16628-230f-423b-b256-c371ddf347dc
# ╟─f7da9df7-e185-43ad-a97b-6e9a9a2d6496
# ╠═ccc25109-49af-4452-8941-2701ce178142
# ╠═41f2837b-66cf-4fe1-8a50-0b9644c3cc7b

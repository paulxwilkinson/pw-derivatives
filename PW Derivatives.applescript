-- PW Derivatives
-- Drop files or folders on this app to run a Photoshop action on each image.
-- Double-click the app to choose which action it runs.
--
-- Replaces the Adobe droplet. It talks to Photoshop through its scripting
-- route ("do javascript"), which keeps working when droplets don't.

property prefsDomain : "com.paulwilkinson.pwderivatives"
property imageExts : {"jpg", "jpeg", "tif", "tiff", "psd", "psb", "png", "dng", "nef", "heic", "webp"}
property sep : "  ›  "

on run
	setup()
end run

on open droppedItems
	set cfg to readPrefs()
	if cfg is missing value then set cfg to setup()
	if cfg is missing value then return
	set {setName, actionName, afterMode} to cfg

	set filePaths to collectFiles(droppedItems)
	if (count of filePaths) is 0 then
		display dialog "There are no image files in what you dropped." buttons {"OK"} default button 1 with title "PW Derivatives"
		return
	end if

	tell application "Adobe Photoshop 2026" to activate

	set doneCount to 0
	set problems to {}
	repeat with p in filePaths
		set r to runOne(contents of p, setName, actionName, afterMode)
		if r is "ok" then
			set doneCount to doneCount + 1
		else
			set end of problems to baseName(contents of p) & ": " & r
		end if
	end repeat

	set msg to "Ran \"" & actionName & "\" on " & doneCount & " of " & (count of filePaths) & " file(s)."
	if (count of problems) > 0 then
		set msg to msg & return & return & "These need a look:" & return
		repeat with i from 1 to (count of problems)
			if i > 12 then
				set msg to msg & "…and " & ((count of problems) - 12) & " more."
				exit repeat
			end if
			set msg to msg & "• " & item i of problems & return
		end repeat
	end if
	display dialog msg buttons {"OK"} default button 1 with title "PW Derivatives"
end open

-- Open one file, run the action on it, then close as configured.
on runOne(posixPath, setName, actionName, afterMode)
	set js to "var p=arguments[0],s=arguments[1],a=arguments[2],m=arguments[3];" & ¬
		"var old=app.displayDialogs;app.displayDialogs=DialogModes.NO;var r='ok';" & ¬
		"try{var d=app.open(new File(p));app.activeDocument=d;app.doAction(a,s);" & ¬
		"if(m!=='leave'){try{d.close(m==='save'?SaveOptions.SAVECHANGES:SaveOptions.DONOTSAVECHANGES);}catch(e){}}" & ¬
		"}catch(e){r=String(e.message||e);}" & ¬
		"app.displayDialogs=old;r;"
	try
		with timeout of 3600 seconds
			tell application "Adobe Photoshop 2026"
				set r to do javascript js with arguments {posixPath, setName, actionName, afterMode}
			end tell
		end timeout
		return r as text
	on error errMsg
		return errMsg
	end try
end runOne

-- Choose the action (listed live from Photoshop) and what to do afterwards.
on setup()
	set listJS to "var out=[];for(var i=1;;i++){var r=new ActionReference();" & ¬
		"r.putIndex(charIDToTypeID('ASet'),i);var d;try{d=executeActionGet(r);}catch(e){break;}" & ¬
		"var sn=d.getString(charIDToTypeID('Nm  '));var n=d.getInteger(charIDToTypeID('NmbC'));" & ¬
		"for(var j=1;j<=n;j++){var r2=new ActionReference();r2.putIndex(charIDToTypeID('Actn'),j);" & ¬
		"r2.putIndex(charIDToTypeID('ASet'),i);var d2=executeActionGet(r2);" & ¬
		"out.push(sn+arguments[0]+d2.getString(charIDToTypeID('Nm  ')));}}out.join('\\n');"
	try
		tell application "Adobe Photoshop 2026"
			set actionText to do javascript listJS with arguments {sep}
		end tell
	on error errMsg
		display dialog "Couldn't read the actions from Photoshop:" & return & errMsg buttons {"OK"} default button 1 with title "PW Derivatives"
		return missing value
	end try

	set choices to paragraphs of actionText
	set current to readPrefs()
	set preselect to {}
	if current is not missing value then
		set cur to (item 1 of current) & sep & (item 2 of current)
		if choices contains cur then set preselect to {cur}
	end if

	set picked to choose from list choices with title "PW Derivatives" with prompt "Which action should PW Derivatives run?" default items preselect
	if picked is false then return missing value
	set picked to item 1 of picked

	set AppleScript's text item delimiters to sep
	set setName to text item 1 of picked
	set actionName to (text items 2 thru -1 of picked) as text
	set AppleScript's text item delimiters to ""

	set modes to {"Close without saving (the action saves its own derivatives)", "Save and close (overwrites the original)", "Leave open"}
	set m to choose from list modes with title "PW Derivatives" with prompt "After the action has run on each file:" default items {item 1 of modes}
	if m is false then return missing value
	set m to item 1 of m
	if m starts with "Close" then
		set afterMode to "close"
	else if m starts with "Save" then
		set afterMode to "save"
	else
		set afterMode to "leave"
	end if

	do shell script "defaults write " & prefsDomain & " setName -string " & quoted form of setName
	do shell script "defaults write " & prefsDomain & " actionName -string " & quoted form of actionName
	do shell script "defaults write " & prefsDomain & " afterMode -string " & afterMode

	display dialog "PW Derivatives will run \"" & actionName & "\" from \"" & setName & "\"." & return & return & "Drop files or folders on it to use it. Double-click it to change the action." buttons {"OK"} default button 1 with title "PW Derivatives"
	return {setName, actionName, afterMode}
end setup

on readPrefs()
	try
		set s to do shell script "defaults read " & prefsDomain & " setName"
		set a to do shell script "defaults read " & prefsDomain & " actionName"
		set m to do shell script "defaults read " & prefsDomain & " afterMode"
		return {s, a, m}
	on error
		return missing value
	end try
end readPrefs

-- All image files in the dropped items, including inside folders.
on collectFiles(theItems)
	set expr to ""
	repeat with e in imageExts
		if expr is not "" then set expr to expr & " -o "
		set expr to expr & "-iname '*." & e & "'"
	end repeat
	set out to {}
	repeat with anItem in theItems
		set pp to POSIX path of anItem
		set found to do shell script "find " & quoted form of pp & " -type f ! -name '.*' \\( " & expr & " \\) | sort"
		repeat with f in paragraphs of found
			if (length of f) > 0 then set end of out to (contents of f)
		end repeat
	end repeat
	return out
end collectFiles

on baseName(p)
	set AppleScript's text item delimiters to "/"
	set n to last text item of p
	set AppleScript's text item delimiters to ""
	return n
end baseName

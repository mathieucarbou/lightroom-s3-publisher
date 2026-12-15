local LrXml = import 'LrXml'

local S3Xml = {}

local function childText(node, wantedName)
	for index = 1, node:childCount() do
		local child = node:childAtIndex(index)
		if child:type() == 'element' and child:name() == wantedName then
			return child:text()
		end
	end
	return nil
end

function S3Xml.parseListObjects(xml)
	local root = assert(LrXml.parseXml(xml), 'invalid S3 XML response')
	local result = {
		objects = {},
		commonPrefixes = {},
		isTruncated = childText(root, 'IsTruncated') == 'true',
		nextContinuationToken = childText(root, 'NextContinuationToken'),
	}
	for index = 1, root:childCount() do
		local child = root:childAtIndex(index)
		if child:type() == 'element' and child:name() == 'Contents' then
			result.objects[#result.objects + 1] = {
				key = childText(child, 'Key'),
				lastModified = childText(child, 'LastModified'),
				eTag = childText(child, 'ETag'),
				size = tonumber(childText(child, 'Size')),
			}
		elseif child:type() == 'element' and child:name() == 'CommonPrefixes' then
			result.commonPrefixes[#result.commonPrefixes + 1] = childText(child, 'Prefix')
		end
	end
	return result
end

function S3Xml.parseError(xml)
	local root = LrXml.parseXml(xml or '')
	if not root then return nil end
	return {
		code = childText(root, 'Code'),
		message = childText(root, 'Message'),
		requestId = childText(root, 'RequestId') or childText(root, 'RequestID'),
	}
end

return S3Xml
